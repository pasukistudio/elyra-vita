#if DEBUG
import SwiftData
import XCTest
@testable import Elyra_Vita

/// Abgleich der Gewohnheiten nach dem Löschen vom Server wieder einschalten
/// (#27, Schritt 6): Was nur noch auf einem Gerät liegt, geht nicht verloren,
/// und bei derselben Gewohnheit gilt die neuere Fassung.
@MainActor
final class HabitReenableTests: XCTestCase {
    private let user = UUID()

    // MARK: Helfer

    private func makeDevice(_ server: FakeSyncBackend) throws -> Device {
        let device = try Device(backend: server, user: user)
        device.syncsHabits = true
        return device
    }

    private func day(_ offset: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: .now)) ?? .now
    }

    private func habit(_ id: UUID, on device: Device) throws -> Habit? {
        try device.context.fetch(FetchDescriptor<Habit>(predicate: #Predicate { $0.id == id })).first
    }

    private func completionCount(on device: Device) throws -> Int {
        try device.context.fetchCount(FetchDescriptor<HabitCompletion>())
    }

    private func rename(_ id: UUID, to name: String, at date: Date, on device: Device) throws {
        let habit = try XCTUnwrap(habit(id, on: device))
        habit.name = name
        habit.updatedAt = date
        try device.context.save()
    }

    private func delete(_ id: UUID, on device: Device) throws {
        try HabitEditing.delete(try XCTUnwrap(habit(id, on: device)), in: device.context, defaults: device.defaults)
    }

    private func state(of device: Device) -> SyncState {
        SyncStateStore(user: user, directory: device.stateDirectory).load()
    }

    /// Beide Geräte hatten dieselbe Gewohnheit mit zwei Haken. Das erste hat vom
    /// Server gelöscht und wieder eingeschaltet, das zweite ist noch aus.
    private func makeErasedPair(
        _ server: FakeSyncBackend, configure: (Habit) -> Void = { _ in }
    ) async throws -> (first: Device, second: Device, id: UUID) {
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let habit = Habit(name: "Lesen")
        configure(habit)
        first.context.insert(habit)
        for offset in [-1, 0] { first.context.insert(HabitCompletion(habitID: habit.id, day: day(offset))) }
        try first.context.save()
        try await first.sync()
        try await second.sync()
        try await first.habitServer.erase()
        try await first.habitServer.enable()
        try await second.sync()
        XCTAssertEqual(HabitSyncConsent.choice(for: user, in: second.defaults), .erasedElsewhere)
        return (first, second, habit.id)
    }

    /// Ein Lauf, bei dem das Hochladen gleich scheitert.
    private func syncWithoutUpload(_ device: Device, _ server: FakeSyncBackend) async throws {
        server.failAfterUpserts = server.upsertedRows
        defer { server.failAfterUpserts = nil }
        do {
            try await device.sync()
            XCTFail("Hochladen gelungen")
        } catch is FakeSyncBackend.Offline {}
    }

    private func assertSettled(_ devices: [Device], _ server: FakeSyncBackend, line: UInt = #line) async throws {
        for device in devices + devices { try await device.sync() }
        for device in devices {
            let quiet = try await device.sync()
            XCTAssertEqual(quiet, SyncReport(), line: line)
            let ids = try device.context.fetch(FetchDescriptor<Habit>()).map { SyncFormat.key($0.id) }
            XCTAssertEqual(Set(ids), server.liveIDs(.habits), line: line)
            XCTAssertEqual(ids.count, Set(ids).count, line: line)
            XCTAssertEqual(try completionCount(on: device), server.liveIDs(.habitCompletions).count, line: line)
            XCTAssertTrue(state(of: device).habitsReported, line: line)
        }
    }

    // MARK: Woanders gelöscht, hier noch da

    func testHabitDeletedElsewhereBeforeSwitchingOnStaysAndComesBack() async throws {
        let server = FakeSyncBackend()
        let (first, second, id) = try await makeErasedPair(server)
        try await first.sync()
        try delete(id, on: first)
        try await first.sync()
        XCTAssertTrue(server.liveIDs(.habits).isEmpty)

        try await second.habitServer.enable()
        try await second.sync()
        XCTAssertNotNil(try habit(id, on: second))
        XCTAssertEqual(try completionCount(on: second), 2)
        XCTAssertEqual(server.liveIDs(.habits), [SyncFormat.key(id)])
        try await assertSettled([first, second], server)
        XCTAssertEqual(try completionCount(on: first), 2)

        // Danach gilt ein Löschen wieder wie immer.
        try delete(id, on: first)
        try await first.sync()
        try await second.sync()
        XCTAssertNil(try habit(id, on: second))
        XCTAssertTrue(server.liveIDs(.habits).isEmpty)
    }

    /// Mit der Gewohnheit gelöschte Haken sind keine zurückgenommenen: Auch der
    /// automatische von heute bleibt, und die Automatik läuft weiter.
    func testAutomaticCheckOfTodayStaysWithTheRestoredHabit() async throws {
        let server = FakeSyncBackend()
        let (first, second, id) = try await makeErasedPair(server) {
            $0.autoMetricRaw = HabitAutoMetric.steps.rawValue
            $0.autoTarget = 5000
        }
        try XCTUnwrap(habit(id, on: second)).autoCheckedDay = day(0)
        try second.context.save()
        try await first.sync()
        try delete(id, on: first)
        try await first.sync()

        try await second.habitServer.enable()
        try await second.sync()
        XCTAssertEqual(try completionCount(on: second), 2)
        XCTAssertNil(try habit(id, on: second)?.autoPausedDay)
        try await assertSettled([first, second], server)
    }

    /// Ohne Netz beim Hochladen, und die Löschmarke kommt danach noch einmal.
    func testRestoredHabitSurvivesAnAbortAndARepeatedDeletionMark() async throws {
        let server = FakeSyncBackend()
        let (first, second, id) = try await makeErasedPair(server)
        try await first.sync()
        try delete(id, on: first)
        try await first.sync()

        try await second.habitServer.enable()
        server.failAfterUpserts = server.upsertedRows
        do {
            try await second.sync()
            XCTFail("Hochladen gelungen")
        } catch is FakeSyncBackend.Offline {}
        XCTAssertTrue(state(of: second).habitsMerged)
        XCTAssertFalse(state(of: second).habitsReported)

        // Wie das nächtliche Leeren: dieselbe gelöschte Zeile mit neuer Nummer.
        server.tables[.habits]?[SyncFormat.key(id)]?["change_seq"] = .int(server.nextSeq(user))
        server.tables[.habits]?[SyncFormat.key(id)]?["name"] = .string("")
        server.failAfterUpserts = nil
        try await second.sync()
        XCTAssertEqual(try habit(id, on: second)?.name, "Lesen")
        try await assertSettled([first, second], server)
        XCTAssertEqual(try habit(id, on: first)?.name, "Lesen")
        XCTAssertEqual(try completionCount(on: first), 2)
    }

    /// Eine neue und eine zurückgeholte gehen im selben Lauf hoch.
    func testRestoredAndNewHabitGoUpTogether() async throws {
        let server = FakeSyncBackend()
        let (first, second, id) = try await makeErasedPair(server)
        try await first.sync()
        try delete(id, on: first)
        try await first.sync()
        second.context.insert(Habit(name: "Neu"))
        try second.context.save()

        try await second.habitServer.enable()
        try await second.sync()
        XCTAssertEqual(server.liveIDs(.habits).count, 2)
        try await assertSettled([first, second], server)
    }

    /// Hier wieder gelöscht, bevor sie hochging: Dann bleibt sie überall weg.
    func testRestoredHabitDeletedBeforeTheUploadStaysGone() async throws {
        let server = FakeSyncBackend()
        let (first, second, id) = try await makeErasedPair(server)
        try await first.sync()
        try delete(id, on: first)
        try await first.sync()
        try await second.habitServer.enable()
        server.failAfterUpserts = server.upsertedRows
        do { try await second.sync() } catch is FakeSyncBackend.Offline {}
        server.failAfterUpserts = nil

        try delete(id, on: second)
        try await assertSettled([first, second], server)
        XCTAssertTrue(server.liveIDs(.habits).isEmpty)
    }

    /// Inzwischen gibt es auf dem Server eine gleiche neue: Sie nimmt die alte auf.
    func testDeletedHabitJoinsAnEqualNewOne() async throws {
        let server = FakeSyncBackend()
        let (first, second, id) = try await makeErasedPair(server)
        try await first.sync()
        try delete(id, on: first)
        let new = Habit(name: "Lesen")
        new.reminderHour = 21
        first.context.insert(new)
        try first.context.save()
        try await first.sync()

        try await second.habitServer.enable()
        try await second.sync()
        XCTAssertNil(try habit(id, on: second))
        XCTAssertNotNil(try habit(new.id, on: second))
        XCTAssertEqual(try habit(new.id, on: second)?.reminderHour, 21, "Einstellungen wie im Konto")
        try await assertSettled([first, second], server)
        XCTAssertEqual(try completionCount(on: first), 2)
        XCTAssertEqual(server.liveIDs(.habits), [SyncFormat.key(new.id)])
    }

    /// Das erste Hochladen scheiterte, bevor es überhaupt eine Löschmarke gab.
    func testDeletionAfterAFailedFirstUploadKeepsWhatIsOnlyHere() async throws {
        let server = FakeSyncBackend()
        let (first, second, id) = try await makeErasedPair(server)
        second.context.insert(HabitCompletion(habitID: id, day: day(-3)))
        try second.context.save()
        try await second.habitServer.enable()
        try await syncWithoutUpload(second, server)

        try await first.sync()
        try delete(id, on: first)
        try await first.sync()
        try await assertSettled([first, second], server)
        XCTAssertEqual(try completionCount(on: first), 3)
    }

    /// Schon geladen, aber noch nichts gemeldet: Bekannt heißt noch nicht gemeldet.
    func testDeletionAfterAnAbortedFirstRunKeepsWhatIsOnlyHere() async throws {
        for failsWhileDownloading in [true, false] {
            let server = FakeSyncBackend()
            let (first, second, id) = try await makeErasedPair(server)
            second.context.insert(HabitCompletion(habitID: id, day: day(-3)))
            try second.context.save()
            try await first.sync()
            try await second.habitServer.enable()
            if failsWhileDownloading {
                server.failRowsOnce = .habitCompletions
                do {
                    try await second.sync()
                    XCTFail("Laden gelungen")
                } catch is FakeSyncBackend.Offline {}
            } else {
                try await syncWithoutUpload(second, server)
            }
            XCTAssertNotNil(state(of: second).fingerprints[SyncState.key(.habits, SyncFormat.key(id))])

            try delete(id, on: first)
            try await first.sync()
            try await second.sync()
            XCTAssertEqual(try completionCount(on: second), 3)
            try await assertSettled([first, second], server)
            XCTAssertEqual(try completionCount(on: first), 3)
        }
    }

    /// Das andere Gerät löscht, während dieses zum ersten Mal hochlädt.
    func testDeletionDuringTheFirstUploadDoesNotHideTheHabit() async throws {
        let server = FakeSyncBackend()
        let (first, second, id) = try await makeErasedPair(server)
        try await second.habitServer.enable()
        let key = SyncFormat.key(id)
        let user = user
        server.beforeHabitUpsertOnce = {
            server.owners["habits/\(key)"] = user
            server.tables[.habits, default: [:]][key] = [
                "id": .string(key), "deleted_at": SyncFormat.timestamp(.now), "change_seq": .int(server.nextSeq(user)),
            ]
        }
        try await second.sync()
        XCTAssertEqual(server.liveIDs(.habits), [key])
        try await assertSettled([first, second], server)
        XCTAssertEqual(try completionCount(on: second), 2)
    }

    /// Das Löschen brach zwischen Haken und Gewohnheit ab, dann holte das andere
    /// Gerät sie zurück: Das löschende nimmt ihr danach keine Haken.
    func testAbortedDeletionDoesNotEmptyTheRestoredHabit() async throws {
        let server = FakeSyncBackend()
        let (first, second, id) = try await makeErasedPair(server)
        try await first.sync()
        try delete(id, on: first)
        server.loseDeleteAnswerOnce = true
        do {
            try await first.sync()
            XCTFail("Löschen gelungen")
        } catch is FakeSyncBackend.Offline {}
        XCTAssertEqual(server.liveIDs(.habits).count, 1)
        XCTAssertTrue(server.liveIDs(.habitCompletions).isEmpty)

        try await second.habitServer.enable()
        try await second.sync()
        XCTAssertEqual(server.liveIDs(.habitCompletions).count, 2)
        // Das Löschen selbst gilt weiter und wird nachgeholt.
        try await assertSettled([first, second], server)
        XCTAssertTrue(server.liveIDs(.habits).isEmpty)
    }

    // MARK: Dieselbe Gewohnheit, verschieden geändert

    /// Das erste Gerät hat früher geändert, aber später hochgeladen.
    func testNewerLocalVersionWinsEvenIfTheOtherArrivedLater() async throws {
        let server = FakeSyncBackend()
        let (first, second, id) = try await makeErasedPair(server)
        try rename(id, to: "Alt", at: .now.addingTimeInterval(-7200), on: first)
        try rename(id, to: "Neuer", at: .now.addingTimeInterval(-3600), on: second)
        try await first.sync()
        try await second.habitServer.enable()
        try await second.sync()
        XCTAssertEqual(try habit(id, on: second)?.name, "Neuer")
        try await assertSettled([first, second], server)
        XCTAssertEqual(try habit(id, on: first)?.name, "Neuer")
    }

    func testNewerVersionOnTheServerWins() async throws {
        let server = FakeSyncBackend()
        let (first, second, id) = try await makeErasedPair(server)
        let changed = Date.now.addingTimeInterval(-3600)
        try rename(id, to: "Neuer", at: changed, on: first)
        try rename(id, to: "Alt", at: .now.addingTimeInterval(-7200), on: second)
        try await first.sync()
        try await second.habitServer.enable()
        try await second.sync()
        XCTAssertEqual(try habit(id, on: second)?.name, "Neuer")
        // Auch hier steht, wann geändert wurde, nicht wann es ankam.
        let date = try XCTUnwrap(habit(id, on: second)).updatedAt
        XCTAssertEqual(date.timeIntervalSince1970, changed.timeIntervalSince1970, accuracy: 0.01)
        try await assertSettled([first, second], server)
    }

    /// Nach einem Abbruch kam noch eine neuere Änderung dazu.
    func testEvenNewerVersionAfterAnAbortWins() async throws {
        let server = FakeSyncBackend()
        let (first, second, id) = try await makeErasedPair(server)
        try rename(id, to: "Alt", at: .now.addingTimeInterval(-7200), on: first)
        try rename(id, to: "Neuer", at: .now.addingTimeInterval(-3600), on: second)
        try await first.sync()
        try await second.habitServer.enable()
        try await syncWithoutUpload(second, server)
        try rename(id, to: "Am neuesten", at: .now.addingTimeInterval(-60), on: first)
        try await first.sync()
        try await assertSettled([first, second], server)
        XCTAssertEqual(try habit(id, on: second)?.name, "Am neuesten")
    }

    /// Nur aus- und wieder eingeschaltet, ohne Löschen vom Server.
    func testNewerVersionWinsAfterAPlainPause() async throws {
        for newerIsLocal in [true, false] {
            let server = FakeSyncBackend()
            let (first, second, id) = try await makeErasedPair(server)
            try await first.sync()
            try await second.habitServer.enable()
            try await assertSettled([first, second], server)
            let epoch = try XCTUnwrap(HabitSyncConsent.epoch(for: user, in: second.defaults))
            HabitSyncConsent.set(.off, for: user, in: second.defaults)
            try rename(id, to: "Erstes", at: .now.addingTimeInterval(newerIsLocal ? -120 : -60), on: first)
            try rename(id, to: "Zweites", at: .now.addingTimeInterval(newerIsLocal ? -60 : -120), on: second)
            try await first.sync()
            HabitSyncConsent.set(.on(epoch: epoch), for: user, in: second.defaults)
            try await assertSettled([first, second], server)
            XCTAssertEqual(try habit(id, on: first)?.name, newerIsLocal ? "Zweites" : "Erstes")
        }
    }

    /// Die Uhr des ersten Geräts geht einen Tag vor.
    func testClockRunningAheadDoesNotBeatALaterChange() async throws {
        let server = FakeSyncBackend()
        let (first, second, id) = try await makeErasedPair(server)
        try rename(id, to: "Falsche Uhr", at: .now, on: first)
        try await first.sync()
        let key = SyncFormat.key(id)
        server.tables[.habits]?[key]?["changed_at"] = SyncFormat.timestamp(.now.addingTimeInterval(86400))
        server.tables[.habits]?[key]?["updated_at"] = SyncFormat.timestamp(.now.addingTimeInterval(-3600))
        try rename(id, to: "Später", at: .now.addingTimeInterval(-1800), on: second)
        try await second.habitServer.enable()
        try await assertSettled([first, second], server)
        XCTAssertEqual(try habit(id, on: first)?.name, "Später")
    }

    /// Erst geht eine Liste hoch; währenddessen wird die Gewohnheit noch einmal geändert.
    func testChangeDuringTheUploadStaysAndGoesUpNext() async throws {
        let server = FakeSyncBackend()
        let (first, second, id) = try await makeErasedPair(server)
        try await first.sync()
        try rename(id, to: "Lesen", at: .now.addingTimeInterval(-7200), on: second)
        let earlier = Date.now.addingTimeInterval(-3600)
        try rename(id, to: "Erst", at: earlier, on: first)
        first.context.insert(ShoppingList(name: "Einkauf"))
        try first.context.save()
        let edited = try XCTUnwrap(habit(id, on: first))
        // Auf Millisekunden aufgerundet läge der Zeitpunkt später als hier.
        let later = Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 - 10).rounded() + 0.0006)
        server.beforeUpsertOnce = {
            edited.name = "Danach"
            edited.updatedAt = later
        }
        try await first.sync()
        let row = try XCTUnwrap(server.tables[.habits]?[SyncFormat.key(id)])
        XCTAssertEqual(row.string("name"), "Erst")
        XCTAssertEqual(row["changed_at"], SyncFormat.timestamp(earlier))
        try first.context.save()
        try await second.habitServer.enable()
        try await assertSettled([first, second], server)
        XCTAssertEqual(try habit(id, on: second)?.name, "Danach")
    }

    /// Öffnen und Speichern ohne Änderung macht die alte Fassung nicht neuer.
    func testSavingWithoutAChangeKeepsTheDate() {
        let habit = Habit(name: "Lesen")
        func configuration(_ name: String) -> HabitUpdateConfiguration {
            HabitUpdateConfiguration(
                name: name, note: habit.note, recurrence: habit.recurrence, weekdaysMask: habit.selectedWeekdaysMask,
                anchorDate: habit.anchorDate, targetCount: habit.targetCount, preset: habit.timePreset,
                hour: habit.reminderHour, minute: habit.reminderMinute, symbolName: habit.symbolName,
                colorName: habit.colorName, weekdayTimes: [:], monthDay: 28, autoMetric: nil, autoTarget: 0
            )
        }
        let date = Date(timeIntervalSince1970: 1_000_000)
        habit.updatedAt = date
        habit.update(with: configuration("Lesen"))
        XCTAssertEqual(habit.updatedAt, date)
        habit.update(with: configuration("Lesen 20 min"))
        XCTAssertGreaterThan(habit.updatedAt, date)
    }

    func testNewerLocalVersionSurvivesAnAbort() async throws {
        let server = FakeSyncBackend()
        let (first, second, id) = try await makeErasedPair(server)
        try rename(id, to: "Alt", at: .now.addingTimeInterval(-7200), on: first)
        try rename(id, to: "Neuer", at: .now.addingTimeInterval(-3600), on: second)
        try await first.sync()
        try await second.habitServer.enable()
        server.failAfterUpserts = server.upsertedRows
        do {
            try await second.sync()
            XCTFail("Hochladen gelungen")
        } catch is FakeSyncBackend.Offline {}
        server.failAfterUpserts = nil
        try await assertSettled([first, second], server)
        XCTAssertEqual(try habit(id, on: first)?.name, "Neuer")
    }

    /// Gleicher Inhalt, nur der Zeitpunkt ist neuer: nichts zu tun.
    func testSameContentWithANewerDateIsNoChange() async throws {
        let server = FakeSyncBackend()
        let (first, second, id) = try await makeErasedPair(server)
        try await first.sync()
        try rename(id, to: "Lesen", at: .now, on: second)
        try await second.habitServer.enable()
        let report = try await second.sync()
        XCTAssertEqual(report, SyncReport())
    }

    /// Eine Zeile von vor der neuen Spalte nennt keinen Zeitpunkt: Es gilt die vom Server.
    func testServerRowWithoutChangeDateWins() async throws {
        let server = FakeSyncBackend()
        let (first, second, id) = try await makeErasedPair(server)
        try rename(id, to: "Server", at: .now.addingTimeInterval(-7200), on: first)
        try await first.sync()
        server.tables[.habits]?[SyncFormat.key(id)]?["changed_at"] = .null
        try rename(id, to: "Hier", at: .now, on: second)
        try await second.habitServer.enable()
        try await second.sync()
        XCTAssertEqual(try habit(id, on: second)?.name, "Server")
    }

    // MARK: Alte IDs

    func testAliasesFollowSeveralMerges() throws {
        let device = try makeDevice(FakeSyncBackend())
        let (a, b, c) = (UUID(), UUID(), UUID())
        HabitMergeAliases.remember(a, as: b, in: device.defaults)
        HabitMergeAliases.remember(b, as: c, in: device.defaults)
        XCTAssertEqual(HabitMergeAliases.current(a, in: device.defaults), c)
        XCTAssertEqual(HabitMergeAliases.current(b, in: device.defaults), c)

        // Wieder zurück: kein Kreis.
        HabitMergeAliases.remember(c, as: a, in: device.defaults)
        for id in [a, b, c] { XCTAssertEqual(HabitMergeAliases.current(id, in: device.defaults), a) }

        HabitMergeAliases.forget([SyncFormat.key(b)], in: device.defaults)
        XCTAssertEqual(HabitMergeAliases.current(b, in: device.defaults), b)
        XCTAssertEqual(HabitMergeAliases.current(c, in: device.defaults), a)
    }

    /// Eine Mitteilung von vor zwei Zusammenlegungen zählt noch.
    func testNotificationFromBeforeTwoMergesStillCounts() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        first.context.insert(Habit(name: "Lesen"))
        try first.context.save()
        try await first.sync()
        let oldest = Habit(name: "Lesen")
        let oldID = oldest.id
        second.context.insert(oldest)
        try second.context.save()
        try await second.sync()

        // Nach dem Löschen legt das erste Gerät sie neu an, mit einer dritten ID.
        try await first.habitServer.erase()
        for habit in try first.context.fetch(FetchDescriptor<Habit>()) { first.context.delete(habit) }
        let latest = Habit(name: "Lesen")
        first.context.insert(latest)
        try first.context.save()
        try await first.habitServer.enable()
        try await first.sync()
        try await second.sync()
        try await second.habitServer.enable()
        try await second.sync()

        let outcome = try HabitNotificationActionHandler.complete(habitID: oldID, in: second.context, now: .now,
                                                                  defaults: second.defaults)
        XCTAssertEqual(outcome, .completed)
        let marks = try second.context.fetch(FetchDescriptor<HabitCompletion>())
        XCTAssertEqual(marks.map(\.habitID), [latest.id])
    }

    /// Liefert der Server eine Gewohnheit selbst, meint ihre ID keine andere mehr.
    func testHabitFromTheServerEndsItsAlias() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let habit = Habit(name: "Laufen")
        first.context.insert(habit)
        try first.context.save()
        try await first.sync()
        HabitMergeAliases.remember(habit.id, as: UUID(), in: second.defaults)
        try await second.sync()
        XCTAssertEqual(HabitMergeAliases.current(habit.id, in: second.defaults), habit.id)
    }

    // MARK: Konten

    /// Nach dem Löschen war ein anderes Konto hier: Beim Zurückkommen gehört alles
    /// wieder der ersten Person, auch eine anderswo gelöschte Gewohnheit.
    func testRestoreWorksAfterAnotherAccountWasHere() async throws {
        let server = FakeSyncBackend()
        let (first, second, id) = try await makeErasedPair(server)
        try await first.sync()
        try delete(id, on: first)
        try await first.sync()

        try second.signOut(keepingData: true)
        let other = UUID()
        second.signIn(as: other)
        try await second.sync()
        XCTAssertTrue(server.liveIDs(.habits, owner: other).isEmpty)
        try second.signOut(keepingData: true)

        second.signIn(as: user)
        try await second.habitServer.enable()
        try await second.sync()
        XCTAssertNotNil(try habit(id, on: second))
        XCTAssertEqual(server.liveIDs(.habits, owner: user), [SyncFormat.key(id)])
        XCTAssertEqual(server.liveIDs(.habitCompletions, owner: user).count, 2)
    }
}
#endif
