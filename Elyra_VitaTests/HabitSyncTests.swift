#if DEBUG
import SwiftData
import XCTest
@testable import Elyra_Vita

/// Persönlicher Abgleich der Gewohnheiten und Abschlüsse (#27, Schritt 3).
@MainActor
final class HabitSyncTests: XCTestCase {
    private let user = UUID()

    // MARK: Helfer

    private func makeDevice(_ server: FakeSyncBackend, syncsHabits: Bool = true, user: UUID? = nil) throws -> Device {
        let device = try Device(backend: server, user: user ?? self.user)
        device.syncsHabits = syncsHabits
        return device
    }

    @discardableResult
    private func makeHabit(_ name: String = "Lesen", on device: Device) throws -> Habit {
        let habit = Habit(name: name)
        device.context.insert(habit)
        try device.context.save()
        return habit
    }

    private func day(_ offset: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: .now)) ?? .now
    }

    private func setDone(_ done: Bool, _ habitID: UUID, daysAgo: Int = 0, on device: Device) throws {
        let habit = try XCTUnwrap(habits(on: device).first { $0.id == habitID })
        XCTAssertTrue(HabitCompletionStore.setDone(
            done, habit: habit, day: day(-daysAgo), completions: try completions(on: device), in: device.context
        ))
        try device.context.save()
    }

    private func habits(on device: Device) throws -> [Habit] {
        try device.context.fetch(FetchDescriptor<Habit>(sortBy: [SortDescriptor(\.name)]))
    }

    private func completions(on device: Device) throws -> [HabitCompletion] {
        try device.context.fetch(FetchDescriptor<HabitCompletion>())
    }

    private func state(of device: Device) -> SyncState {
        SyncStateStore(user: device.user, directory: device.stateDirectory).load()
    }

    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    private let validHabit: SyncRow = [
        "name": .string("Lesen"), "note": .string(""), "recurrence": .string("daily"), "weekdays_mask": .int(0),
        "target_count": .int(1), "start_day": .string("2026-12-01"), "time_preset": .string("morning"),
        "reminder_hour": .int(8), "reminder_minute": .int(0), "weekday_times": .string(""), "month_day": .int(0),
        "is_archived": .bool(false), "sort_order": .int(0), "symbol_name": .string(""), "color_name": .string(""),
        "auto_metric": .string(""), "auto_target": .number(0), "pauses": .string(""),
    ]

    // MARK: Hin und zurück

    func testHabitTravelsUnchangedWithoutTheHealthDayState() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let habit = try makeHabit("Spazieren", on: first)
        habit.note = "Mit „Hund“ & Leine"
        habit.recurrenceRawValue = "selectedDays"
        habit.selectedWeekdaysMask = 42
        habit.targetCount = 3
        habit.timePresetRawValue = "custom"
        habit.reminderHour = 7
        habit.reminderMinute = 45
        habit.weekdayTimesRaw = "2=07:30,6=13:00"
        habit.monthDay = 31
        habit.isArchived = true
        habit.sortOrder = 4
        habit.symbolName = "figure.walk"
        habit.colorName = "blue"
        habit.autoMetricRaw = "sleepHours"
        habit.autoTarget = 7.5
        habit.pausesRaw = "2026-12-20/2027-01-16;2027-03-01/"
        habit.autoCheckedDay = day(0)
        habit.autoPausedDay = day(0)
        try first.context.save()
        try setDone(true, habit.id, on: first)

        let report = try await first.sync()
        XCTAssertEqual(report.uploaded, 2)
        let stored = try XCTUnwrap(server.tables[.habits]?[SyncFormat.key(habit.id)])
        XCTAssertFalse(stored.keys.contains { $0.contains("checked") || $0.contains("paused") })
        XCTAssertEqual(Set(server.tables[.habitCompletions]?.values.first?.keys.map { $0 } ?? []),
                       ["id", "habit_id", "day", "completed_at", "deleted_at", "change_seq", "sync_epoch", "updated_at"],
                       "nur erledigt, keine Herkunft und kein Messwert")

        let second = try makeDevice(server)
        let received = try await second.sync()
        XCTAssertEqual(received.received, 2)
        XCTAssertEqual(received.uploaded, 0)
        let copy = try XCTUnwrap(habits(on: second).first)
        XCTAssertEqual(copy.id, habit.id)
        XCTAssertEqual(copy.name, "Spazieren")
        XCTAssertEqual(copy.note, "Mit „Hund“ & Leine")
        XCTAssertEqual(copy.recurrence, .selectedDays)
        XCTAssertEqual(copy.selectedWeekdaysMask, 42)
        XCTAssertEqual(copy.targetCount, 3)
        XCTAssertEqual(copy.timePreset, .custom)
        XCTAssertEqual(copy.reminderHour, 7)
        XCTAssertEqual(copy.reminderMinute, 45)
        XCTAssertEqual(copy.weekdayTimes, [2: 450, 6: 780])
        XCTAssertEqual(copy.monthDay, 31)
        XCTAssertTrue(copy.isArchived)
        XCTAssertEqual(copy.sortOrder, 4)
        XCTAssertEqual(copy.symbolName, "figure.walk")
        XCTAssertEqual(copy.colorName, "blue")
        XCTAssertEqual(copy.autoMetric, .sleepHours)
        XCTAssertEqual(copy.autoTarget, 7.5)
        XCTAssertEqual(copy.pausesRaw, habit.pausesRaw)
        XCTAssertEqual(copy.anchorDate, day(0))
        XCTAssertNil(copy.autoCheckedDay)
        XCTAssertNil(copy.autoPausedDay)
        let completion = try XCTUnwrap(completions(on: second).first)
        XCTAssertEqual(completion.id, HabitCompletion.stableID(habitID: habit.id, day: day(0)))
        XCTAssertEqual(completion.day, day(0))

        // Die eigenen Zeilen kommen zurück: hier bleibt der Tageszustand, nichts geht erneut hoch.
        let echo = try await first.sync()
        XCTAssertEqual(echo, SyncReport())
        XCTAssertEqual(habit.autoCheckedDay, day(0))
        XCTAssertEqual(habit.autoPausedDay, day(0))
        let again = try await second.sync()
        XCTAssertEqual(again, SyncReport())
    }

    func testCheckUncheckAndCheckAgainAcrossTwoDevices() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let habit = try makeHabit(on: first)
        try await first.sync()
        try await second.sync()

        // B hakt ab, A bekommt es.
        try setDone(true, habit.id, on: second)
        try await second.sync()
        try await first.sync()
        XCTAssertEqual(try completions(on: first).count, 1)

        // A nimmt zurück, B bekommt es.
        try setDone(false, habit.id, on: first)
        let undone = try await first.sync()
        XCTAssertEqual(undone.deletedOnServer, 1)
        try await second.sync()
        XCTAssertTrue(try completions(on: second).isEmpty)
        XCTAssertTrue(server.liveIDs(.habitCompletions).isEmpty)

        // Wieder abgehakt: dieselbe Zeile gilt wieder.
        try setDone(true, habit.id, on: second)
        let revived = try await second.sync()
        XCTAssertEqual(revived.uploaded, 1)
        XCTAssertEqual(server.tables[.habitCompletions]?.count, 1)
        XCTAssertEqual(server.liveIDs(.habitCompletions).count, 1)
        try await first.sync()
        XCTAssertEqual(try completions(on: first).count, 1)
        let quiet1 = try await first.sync()
        let quiet2 = try await second.sync()
        XCTAssertEqual(quiet1, SyncReport())
        XCTAssertEqual(quiet2, SyncReport())
    }

    /// Zurückgenommen und vor dem nächsten Lauf wieder abgehakt.
    func testUncheckAndCheckBetweenTwoRunsKeepsTheRow() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let habit = try makeHabit(on: first)
        try setDone(true, habit.id, on: first)
        try await first.sync()
        try setDone(false, habit.id, on: first)
        try setDone(true, habit.id, on: first)
        let report = try await first.sync()
        XCTAssertEqual(report.deletedOnServer, 0)
        XCTAssertEqual(server.liveIDs(.habitCompletions).count, 1)
    }

    /// Ohne Netz auf beiden Geräten abgehakt: eine Zeile.
    func testSameDayCheckedOnBothDevicesIsOneRow() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let habit = try makeHabit(on: first)
        try await first.sync()
        try await second.sync()
        try setDone(true, habit.id, on: first)
        try setDone(true, habit.id, on: second)
        try await first.sync()
        try await second.sync()
        try await first.sync()
        XCTAssertEqual(server.tables[.habitCompletions]?.count, 1)
        XCTAssertEqual(try completions(on: first).count, 1)
        XCTAssertEqual(try completions(on: second).count, 1)
        XCTAssertEqual(SyncFormat.timestamp(try completions(on: first)[0].completedAt),
                       SyncFormat.timestamp(try completions(on: second)[0].completedAt))
    }

    // MARK: Erinnerungen und Health-Automatik

    /// Nur was sich hier wirklich ändert, plant die Erinnerungen neu.
    func testOnlyRealChangesFromTheServerAreReported() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let habit = try makeHabit(on: first)
        try await first.sync()
        XCTAssertEqual(first.habitChangeCalls, 0, "hochladen ändert hier nichts")
        try await second.sync()
        XCTAssertEqual(second.habitChangeCalls, 1, "neue Gewohnheit")

        // Abgehakt, zurückgenommen, geändert und gelöscht: je einmal.
        try setDone(true, habit.id, on: first)
        try await first.sync()
        try await second.sync()
        XCTAssertEqual(second.habitChangeCalls, 2)
        try setDone(false, habit.id, on: first)
        try await first.sync()
        try await second.sync()
        XCTAssertEqual(second.habitChangeCalls, 3)
        habit.reminderHour = 19
        try setDone(true, habit.id, on: first)
        try await first.sync()
        try await second.sync()
        XCTAssertEqual(second.habitChangeCalls, 4, "Gewohnheit und Haken zusammen einmal")
        first.context.insert(ShoppingList(name: "Einkauf"))
        try first.context.save()
        try await first.sync()
        try await second.sync()
        try await second.sync()
        XCTAssertEqual(second.habitChangeCalls, 4, "andere Tabellen und ruhige Läufe zählen nicht")
        try SyncLocalStore.deleteHabitRows(ids: [habit.id], from: .habits, in: first.context)
        try first.context.save()
        try await first.sync()
        try await second.sync()
        XCTAssertEqual(second.habitChangeCalls, 5)
        // Eigene Zeilen, die nur zurückkommen.
        try await first.sync()
        XCTAssertEqual(first.habitChangeCalls, 0)
    }

    /// Der Abbruch kommt nach den Gewohnheiten: Sie sind schon hier, also gilt die Meldung.
    func testChangesAreReportedEvenIfTheRunFailsLater() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        try makeHabit(on: first)
        try await first.sync()
        server.failRowsOnce = .habitCompletions
        do {
            try await second.sync()
            XCTFail("Abbruch erwartet")
        } catch {}
        XCTAssertEqual(try habits(on: second).count, 1)
        XCTAssertEqual(second.habitChangeCalls, 1)
    }

    private func makeWalk(on device: Device) throws -> Habit {
        let habit = try makeHabit("Spazieren", on: device)
        habit.autoMetricRaw = HabitAutoMetric.steps.rawValue
        habit.autoTarget = 8000
        try device.context.save()
        return habit
    }

    /// Die Automatik läuft mit erreichtem Ziel; liefert, ob sie abgehakt hat.
    @discardableResult
    private func autoCheck(on device: Device) throws -> Bool {
        let checked = try HabitAutoCheck.apply(values: [.steps: 9000], in: device.context)
        try device.context.save()
        return !checked.isEmpty
    }

    func testUncheckStopsTheHealthAutomationOnTheOtherDevice() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let habit = try makeWalk(on: first)
        XCTAssertTrue(try autoCheck(on: first))
        try await first.sync()
        try await second.sync()
        XCTAssertEqual(try completions(on: second).count, 1)

        try setDone(false, habit.id, on: first)
        try await first.sync()
        try await second.sync()
        XCTAssertFalse(try autoCheck(on: second), "bleibt heute zurückgenommen")
        for device in [first, second, first, second] { try await device.sync() }
        XCTAssertTrue(try completions(on: first).isEmpty)
        XCTAssertTrue(try completions(on: second).isEmpty)
        XCTAssertTrue(server.liveIDs(.habitCompletions).isEmpty)

        // Von Hand geht es weiter, auf jedem Gerät.
        try setDone(true, habit.id, on: second)
        for device in [second, first] { try await device.sync() }
        XCTAssertEqual(try completions(on: first).count, 1)
    }

    /// Das zweite Gerät hakt beim Öffnen ab, bevor es vom Zurücknehmen weiß.
    func testAutomaticCheckBeforeTheSyncYieldsToTheUncheck() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let habit = try makeWalk(on: first)
        try await first.sync()
        try await second.sync()
        try autoCheck(on: first)
        try await first.sync()
        try setDone(false, habit.id, on: first)
        try await first.sync()

        XCTAssertTrue(try autoCheck(on: second))
        try await second.sync()
        XCTAssertTrue(try completions(on: second).isEmpty)
        XCTAssertFalse(try autoCheck(on: second))
        for device in [first, second] { try await device.sync() }
        XCTAssertTrue(server.liveIDs(.habitCompletions).isEmpty)
        XCTAssertTrue(try completions(on: first).isEmpty)
    }

    /// Von Hand abgehakt gilt, auch wenn der andere eben zurückgenommen hat.
    func testManualCheckBeforeTheSyncStays() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let habit = try makeWalk(on: first)
        try await first.sync()
        try await second.sync()
        try setDone(true, habit.id, on: first)
        try await first.sync()
        try setDone(false, habit.id, on: first)
        try await first.sync()

        try setDone(true, habit.id, on: second)
        for device in [second, first] { try await device.sync() }
        XCTAssertEqual(server.liveIDs(.habitCompletions).count, 1)
        XCTAssertEqual(try completions(on: first).count, 1)
        XCTAssertNil(try habits(on: second).first?.autoPausedDay)
    }

    /// Nach dem eigenen Zurücknehmen ein neues Ziel: Die Automatik darf wieder
    /// abhaken, auch wenn die eigene Löschung erst danach zurückkommt.
    func testOwnUncheckComingBackDoesNotStopANewGoal() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let habit = try makeWalk(on: first)
        try autoCheck(on: first)
        try await first.sync()
        try setDone(false, habit.id, on: first)
        try await first.sync()
        XCTAssertEqual(state(of: first).sentUnchecks.count, 1)

        habit.autoTarget = 7000
        habit.autoPausedDay = nil
        XCTAssertTrue(try autoCheck(on: first))
        try await first.sync()
        XCTAssertEqual(try completions(on: first).count, 1)
        XCTAssertNil(habit.autoPausedDay)
        XCTAssertEqual(server.liveIDs(.habitCompletions).count, 1)
        XCTAssertTrue(state(of: first).sentUnchecks.isEmpty)
    }

    /// Dasselbe, wenn beim Zurücknehmen nur die Antwort des Servers verloren ging.
    func testOwnUncheckWithLostAnswerDoesNotStopANewGoal() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let habit = try makeWalk(on: first)
        try autoCheck(on: first)
        try await first.sync()
        try setDone(false, habit.id, on: first)
        server.loseDeleteAnswerOnce = true
        do {
            try await first.sync()
            XCTFail("Abbruch erwartet")
        } catch {}

        habit.autoTarget = 7000
        habit.autoPausedDay = nil
        XCTAssertTrue(try autoCheck(on: first))
        try await first.sync()
        XCTAssertNil(habit.autoPausedDay)
        if try completions(on: first).isEmpty { XCTAssertTrue(try autoCheck(on: first)) }
        try await first.sync()
        XCTAssertEqual(server.liveIDs(.habitCompletions).count, 1)
    }

    /// Automatisch abgehakt, aber erst nach Mitternacht abgeglichen.
    func testYesterdaysAutomaticCheckYieldsAfterMidnight() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let habit = try makeWalk(on: first)
        try await first.sync()
        try await second.sync()
        try setDone(true, habit.id, daysAgo: 1, on: first)
        try await first.sync()
        try setDone(false, habit.id, daysAgo: 1, on: first)
        try await first.sync()

        try setDone(true, habit.id, daysAgo: 1, on: second)
        let copy = try XCTUnwrap(habits(on: second).first)
        copy.autoCheckedDay = day(-1)
        try second.context.save()
        for device in [second, first] { try await device.sync() }
        XCTAssertTrue(try completions(on: second).isEmpty)
        XCTAssertTrue(server.liveIDs(.habitCompletions).isEmpty)
        XCTAssertNil(copy.autoPausedDay, "heute läuft die Automatik")
        XCTAssertTrue(try autoCheck(on: second))
    }

    /// Ein Haken von gestern oder ohne Automatik hält nichts an.
    func testOnlyTodaysUncheckStopsTheAutomation() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let walk = try makeWalk(on: first)
        let read = try makeHabit(on: first)
        try setDone(true, walk.id, daysAgo: 1, on: first)
        try setDone(true, read.id, on: first)
        try await first.sync()
        try await second.sync()
        try setDone(false, walk.id, daysAgo: 1, on: first)
        try setDone(false, read.id, on: first)
        try await first.sync()
        try await second.sync()
        XCTAssertTrue(try completions(on: second).isEmpty)
        XCTAssertTrue(try habits(on: second).allSatisfy { $0.autoPausedDay == nil })
        XCTAssertTrue(try autoCheck(on: second))
    }

    // MARK: Löschen

    func testDeletingAHabitTakesItsCompletionsAlongAndIsNoMassDeletion() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let habit = try makeHabit(on: first)
        let other = try makeHabit("Wasser", on: first)
        for offset in 0 ..< 40 { try setDone(true, habit.id, daysAgo: offset, on: first) }
        try setDone(true, other.id, on: first)
        try await first.sync()
        try await second.sync()

        try SyncLocalStore.deleteHabitRows(ids: [habit.id], from: .habits, in: first.context)
        try first.context.save()
        let report = try await first.sync()
        XCTAssertEqual(report.deletedOnServer, 41)
        try await second.sync()
        XCTAssertEqual(try habits(on: second).map(\.name), ["Wasser"])
        XCTAssertEqual(try completions(on: second).map(\.habitID), [other.id])
    }

    /// Das andere Gerät hat nur die Gewohnheit gelöscht gemeldet (Abbruch vor
    /// den Abschlüssen): kein Löschschutz, die Abschlüsse gehen mit.
    func testHalfReportedDeletionDoesNotStopTheOtherDevice() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let habit = try makeHabit(on: first)
        for offset in 0 ..< 40 { try setDone(true, habit.id, daysAgo: offset, on: first) }
        try await first.sync()
        try await server.backend(for: user).markDeleted([SyncFormat.key(habit.id)], in: .habits, habitEpoch: 1)

        let report = try await first.sync()
        XCTAssertEqual(report.deletedOnServer, 40)
        XCTAssertTrue(try completions(on: first).isEmpty)
        XCTAssertTrue(server.liveIDs(.habitCompletions).isEmpty)
    }

    func testLosingManyHabitsIsStillHeldBack() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        for number in 0 ..< 25 { try makeHabit("Gewohnheit \(number)", on: first) }
        try await first.sync()
        try habits(on: first).forEach(first.context.delete)
        try first.context.save()
        do {
            try await first.sync()
            XCTFail("Löschschutz greift nicht")
        } catch let SyncError.tooManyDeletions(count) {
            XCTAssertEqual(count, 25)
        }
        XCTAssertEqual(server.liveIDs(.habits).count, 25)
    }

    // MARK: Tage und Zeitzonen

    func testDayTextAndFingerprintSurviveAChangeOfTimeZone() throws {
        let device = try makeDevice(FakeSyncBackend())
        let berlin = calendar("Europe/Berlin")
        let start = berlin.date(from: DateComponents(year: 2026, month: 12, day: 18))!
        let habit = Habit(name: "Lesen", anchorDate: start)
        device.context.insert(habit)
        device.context.insert(HabitCompletion(habitID: habit.id, day: start, calendar: berlin))
        try device.context.save()

        let home = try SyncLocalStore.habitRows(of: .habitCompletions, in: device.context, calendar: berlin)
        let homeHabit = try SyncLocalStore.habitRows(of: .habits, in: device.context, calendar: berlin)
        XCTAssertEqual(home.values.first?.string("day"), "2026-12-18")
        XCTAssertEqual(homeHabit.values.first?.string("start_day"), "2026-12-18")
        for zone in ["America/Los_Angeles", "Asia/Tokyo", "Asia/Kathmandu", "UTC"] {
            let away = calendar(zone)
            XCTAssertEqual(try SyncLocalStore.habitRows(of: .habitCompletions, in: device.context, calendar: away)
                .mapValues(SyncFingerprint.of), home.mapValues(SyncFingerprint.of), zone)
            XCTAssertEqual(try SyncLocalStore.habitRows(of: .habits, in: device.context, calendar: away)
                .mapValues(SyncFingerprint.of), homeHabit.mapValues(SyncFingerprint.of), zone)
            // Die eigene Zeile kommt in der anderen Zeitzone zurück: nichts ändert sich.
            XCTAssertTrue(try SyncLocalStore.applyHabitRows(Array(home.values), to: .habitCompletions,
                                                            in: device.context, calendar: away).isEmpty, zone)
            XCTAssertTrue(try SyncLocalStore.applyHabitRows(Array(homeHabit.values), to: .habits,
                                                            in: device.context, calendar: away).isEmpty, zone)
        }
        XCTAssertEqual(try completions(on: device).count, 1)
    }

    /// Neue Gewohnheiten tragen den Zeitpunkt der Anlage; nach dem Abgleich
    /// steht dort Mitternacht desselben Tages.
    func testStartDayWithATimeOfDayBecomesMidnight() throws {
        let device = try makeDevice(FakeSyncBackend())
        let berlin = calendar("Europe/Berlin")
        let evening = berlin.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 21, minute: 7, second: 13))!
        let habit = Habit(name: "Lesen", anchorDate: evening)
        device.context.insert(habit)
        let rows = try SyncLocalStore.habitRows(of: .habits, in: device.context, calendar: berlin)
        XCTAssertEqual(rows.values.first?.string("start_day"), "2026-12-18")
        try SyncLocalStore.applyHabitRows(Array(rows.values), to: .habits, in: device.context, calendar: berlin)
        XCTAssertEqual(habit.anchorDate, berlin.date(from: DateComponents(year: 2026, month: 12, day: 18)))
        XCTAssertEqual(try SyncLocalStore.habitRows(of: .habits, in: device.context, calendar: berlin)
            .mapValues(SyncFingerprint.of), rows.mapValues(SyncFingerprint.of))
    }

    /// Ein alter Abschluss mit zufälliger ID geht trotzdem mit der festen hoch,
    /// Doppelte desselben Tages als eine Zeile.
    func testLegacyCompletionsUseTheFixedID() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let habit = try makeHabit(on: first)
        for _ in 0 ..< 2 {
            let completion = HabitCompletion(habitID: habit.id, day: day(0))
            completion.id = UUID()
            first.context.insert(completion)
        }
        try first.context.save()
        try await first.sync()
        XCTAssertEqual(server.liveIDs(.habitCompletions),
                       [SyncFormat.key(HabitCompletion.stableID(habitID: habit.id, day: day(0)))])
        let quiet = try await first.sync()
        XCTAssertEqual(quiet, SyncReport())
    }

    // MARK: Zustimmung und Server ohne Tabellen

    func testWithoutConsentNothingLeavesTheDevice() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server, syncsHabits: false)
        let habit = try makeHabit(on: first)
        try setDone(true, habit.id, on: first)
        let before = try await first.sync()
        XCTAssertEqual(before, SyncReport())
        XCTAssertNil(server.tables[.habits])
        XCTAssertFalse(server.rowRequests.contains { $0.table.group == .habits })
        XCTAssertTrue(state(of: first).habitsAvailable, "der Schalter darf erscheinen")

        // Eingeschaltet: geht auch ohne neue lokale Änderung hoch.
        first.syncsHabits = true
        let on = try await first.sync(localChanges: false)
        XCTAssertEqual(on.uploaded, 2)

        // Ausgeschaltet: hier und dort bleibt alles, neues bleibt hier.
        first.syncsHabits = false
        try setDone(true, habit.id, daysAgo: 1, on: first)
        let off = try await first.sync()
        XCTAssertEqual(off, SyncReport())
        XCTAssertEqual(server.liveIDs(.habitCompletions).count, 1)
        XCTAssertEqual(try completions(on: first).count, 2)

        // Wieder ein: das Versäumte geht hoch.
        first.syncsHabits = true
        let resumed = try await first.sync(localChanges: false)
        XCTAssertEqual(resumed.uploaded, 1)
    }

    func testHabitsAreNotEvenProbedWhenNotOffered() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        first.offersHabits = false
        try makeHabit(on: first)
        let report = try await first.sync()
        XCTAssertEqual(report, SyncReport())
        XCTAssertEqual(server.habitProbes, 0)
        XCTAssertFalse(state(of: first).isSynced(.habits))
    }

    func testServerWithoutTablesKeepsHabitsLocalAndListsWorkAsBefore() async throws {
        let server = FakeSyncBackend()
        server.supportsHabits = false
        let first = try makeDevice(server)
        try makeHabit(on: first)
        first.context.insert(ShoppingList(name: "Einkauf"))
        try first.context.save()
        // Der nachgebildete Server wirft, sobald jemand die Tabellen anfasst.
        let report = try await first.sync()
        XCTAssertEqual(report.uploaded, 1)
        XCTAssertEqual(try habits(on: first).count, 1)
        XCTAssertFalse(state(of: first).habitsAvailable)
        XCTAssertEqual(state(of: first).format, SyncState.currentFormat)

        server.supportsHabits = true
        let later = try await first.sync(localChanges: false)
        XCTAssertEqual(later.uploaded, 1)
        XCTAssertEqual(server.liveIDs(.habits).count, 1)
    }

    func testDeviceWithAdvancedCounterStillGetsAllHabits() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server, syncsHabits: false)
        try makeHabit(on: first)
        first.context.insert(ShoppingList(name: "Einkauf"))
        try first.context.save()
        try await first.sync()
        try await second.sync()
        XCTAssertTrue(try habits(on: second).isEmpty)
        second.syncsHabits = true
        let report = try await second.sync(localChanges: false)
        XCTAssertEqual(report.received, 1)
        XCTAssertEqual(try second.lists().count, 1)
    }

    func testConsentIsRememberedPerAccount() throws {
        let suite = "HabitSyncTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let other = UUID()
        XCTAssertEqual(HabitSyncConsent.choice(for: user, in: defaults), .undecided)
        XCTAssertNil(HabitSyncConsent.epoch(for: user, in: defaults))
        HabitSyncConsent.set(.on(epoch: 3), for: user, in: defaults)
        XCTAssertEqual(HabitSyncConsent.choice(for: user, in: defaults), .on(epoch: 3))
        XCTAssertEqual(HabitSyncConsent.epoch(for: user, in: defaults), 3)
        XCTAssertEqual(HabitSyncConsent.choice(for: other, in: defaults), .undecided)
        HabitSyncConsent.set(.off, for: user, in: defaults)
        XCTAssertEqual(HabitSyncConsent.choice(for: user, in: defaults), .off)
        HabitSyncConsent.forget(user, in: defaults)
        XCTAssertEqual(HabitSyncConsent.choice(for: user, in: defaults), .undecided)
    }

    // MARK: Nur persönlich

    func testHabitsNeverRunInAHouseholdAndSurviveLeavingIt() async throws {
        let server = FakeSyncBackend()
        let household = UUID()
        let partner = UUID()
        server.addMember(user, to: household)
        server.addMember(partner, to: household)
        let first = try makeDevice(server)
        let other = try makeDevice(server, user: partner)
        let habit = try makeHabit(on: first)
        try setDone(true, habit.id, on: first)
        // Ein Haushalt mit eigenem Zählerstand, damit er wirklich durchlaufen wird.
        let list = ShoppingList(name: "Einkauf")
        first.context.insert(list)
        try first.context.save()
        try await first.sync()
        server.shareShoppingList(list.id, owner: user, into: household)
        try await first.sync()
        try await other.sync()

        XCTAssertTrue(server.rowRequests.contains { $0.scope == household })
        XCTAssertFalse(server.rowRequests.contains { $0.table.group == .habits && $0.scope == household })
        XCTAssertTrue(server.tables[.habits]?.values.allSatisfy { $0.uuid("household_id") == nil } == true)
        XCTAssertTrue(try habits(on: other).isEmpty, "Mitglieder sehen nichts")

        server.removeMember(user, from: household)
        try await first.sync()
        XCTAssertTrue(try first.lists().isEmpty)
        XCTAssertEqual(try habits(on: first).count, 1)
        XCTAssertEqual(try completions(on: first).count, 1)
        XCTAssertEqual(server.liveIDs(.habits).count, 1)
        let quiet = try await first.sync()
        XCTAssertEqual(quiet, SyncReport())
    }

    func testGroupRunsOnlyInThePersonalScope() {
        XCTAssertTrue(SyncTableGroup.habits.isPersonalOnly)
        XCTAssertEqual(SyncTableGroup.habits.tables, [.habits, .habitCompletions])
        var state = SyncState()
        state.habitsAvailable = true
        XCTAssertFalse(state.isSynced(.habits), "erst mit Zustimmung")
        state.habitsEnabled = true
        XCTAssertEqual(state.syncedGroups(household: nil), [.lists, .habits])
        XCTAssertEqual(state.syncedGroups(household: "h"), [.lists])
        XCTAssertEqual(SyncState.currentFormat, 6)
    }

    func testHabitsOfAnotherAccountStayOnTheDevice() async throws {
        let server = FakeSyncBackend()
        let device = try makeDevice(server)
        let habit = try makeHabit(on: device)
        try await device.sync()
        let newcomer = UUID()
        device.signIn(as: newcomer)
        try setDone(true, habit.id, on: device)
        try await device.sync()
        XCTAssertTrue(server.liveIDs(.habits, owner: newcomer).isEmpty)
        XCTAssertTrue(server.liveIDs(.habitCompletions, owner: newcomer).isEmpty)
        XCTAssertEqual(try habits(on: device).count, 1)
    }

    // MARK: Grenzen

    func testInvalidHabitStaysLocalAndDoesNotStopTheSync() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        try makeHabit("Gut", on: first)
        let bad = try makeHabit("Schritte", on: first)
        bad.autoMetricRaw = "steps"
        bad.autoTarget = 499
        try first.context.save()
        try setDone(true, bad.id, on: first)

        let report = try await first.sync()
        XCTAssertEqual(report.uploaded, 1)
        let kept = state(of: first).keptLocal
        XCTAssertEqual(kept, [SyncKeptLocal.key(scope: SyncState.personalScope, table: .habits, reason: .invalid): 1])
        XCTAssertTrue(SyncKeptLocal.message(for: kept)?.hasPrefix("Eine Gewohnheit passt nicht in den Abgleich") == true)

        // Korrigiert geht sie samt Abschluss hoch.
        bad.autoTarget = 500
        try first.context.save()
        let fixed = try await first.sync()
        XCTAssertEqual(fixed.uploaded, 2)
        XCTAssertTrue(state(of: first).keptLocal.isEmpty)
    }

    func testCompletionInTheFutureStaysLocal() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let habit = try makeHabit(on: first)
        first.context.insert(HabitCompletion(habitID: habit.id, day: day(5)))
        try first.context.save()
        let report = try await first.sync()
        XCTAssertEqual(report.uploaded, 1)
        XCTAssertEqual(try completions(on: first).count, 1)
        XCTAssertEqual(SyncKeptLocal.message(for: state(of: first).keptLocal),
                       "Ein Haken einer Gewohnheit liegt in der Zukunft oder vor dem Jahr 2000 und bleibt nur auf diesem Gerät.")
    }

    func testHabitsAboveTheLimitStayLocal() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        for number in 0 ..< 501 { first.context.insert(Habit(name: "Gewohnheit \(number)")) }
        try first.context.save()
        let report = try await first.sync()
        XCTAssertEqual(report.uploaded, 500)
        XCTAssertEqual(try habits(on: first).count, 501)
        XCTAssertEqual(SyncKeptLocal.message(for: state(of: first).keptLocal),
                       "Es lassen sich höchstens 500 Gewohnheiten abgleichen. Eine weitere bleibt nur auf diesem Gerät.")
    }

    func testHabitRulesMatchTheDatabase() {
        XCTAssertTrue(HabitSyncRules.isValidHabit(validHabit))
        func isValid(_ key: String, _ value: SyncValue) -> Bool {
            var row = validHabit
            row[key] = value
            return HabitSyncRules.isValidHabit(row)
        }
        func text(_ count: Int) -> SyncValue { .string(String(repeating: "ä", count: count)) }

        for (key, max) in [("name", 200), ("note", 10000), ("weekday_times", 200), ("symbol_name", 100),
                           ("color_name", 50), ("pauses", 2000)] {
            XCTAssertTrue(isValid(key, text(0)), key)
            XCTAssertTrue(isValid(key, text(max)), key)
            XCTAssertFalse(isValid(key, text(max + 1)), key)
            XCTAssertFalse(isValid(key, .string("a\u{0}b")), key)
        }
        // Postgres zählt Unicode-Zeichen, nicht sichtbare Zeichen.
        XCTAssertFalse(isValid("name", .string(String(repeating: "👩‍👩‍👧", count: 41))))

        let ranges: [(String, ClosedRange<Int>)] = [
            ("weekdays_mask", 0 ... 127), ("target_count", 1 ... 31), ("reminder_hour", 0 ... 23),
            ("reminder_minute", 0 ... 59), ("month_day", 0 ... 31),
            ("sort_order", Int(Int32.min) ... Int(Int32.max)),
        ]
        for (key, range) in ranges {
            XCTAssertTrue(isValid(key, .int(range.lowerBound)), key)
            XCTAssertTrue(isValid(key, .int(range.upperBound)), key)
            XCTAssertFalse(isValid(key, .int(range.lowerBound - 1)), key)
            XCTAssertFalse(isValid(key, .int(range.upperBound + 1)), key)
        }

        // Die festen Werte der App und des Servers sind dieselben.
        XCTAssertEqual(HabitSyncRules.recurrences, Set(HabitRecurrence.allCases.map(\.rawValue)))
        XCTAssertEqual(HabitSyncRules.timePresets, Set(HabitTimePreset.allCases.map(\.rawValue)))
        XCTAssertEqual(Set(HabitSyncRules.autoTargets.keys), Set(HabitAutoMetric.allCases.map(\.rawValue)))
        for key in ["recurrence", "time_preset", "auto_metric"] {
            XCTAssertFalse(isValid(key, .string("unbekannt")), key)
        }
        XCTAssertFalse(isValid("recurrence", .string("")))
        for day in ["2026-02-30", "", "2026-1-1"] { XCTAssertFalse(isValid("start_day", .string(day)), day) }
    }

    func testAutoTargetRulesMatchTheDatabase() {
        func isValid(_ target: Double, _ metric: String) -> Bool {
            HabitSyncRules.isValidTarget(SyncFormat.value(target), metric: metric)
        }
        XCTAssertTrue(isValid(0, ""))
        XCTAssertFalse(isValid(1, ""))
        XCTAssertFalse(isValid(0.001, ""))
        for metric in HabitAutoMetric.allCases {
            let range = metric.range
            XCTAssertTrue(isValid(0, metric.rawValue), metric.rawValue)
            XCTAssertTrue(isValid(range.lowerBound, metric.rawValue), metric.rawValue)
            XCTAssertTrue(isValid(range.upperBound, metric.rawValue), metric.rawValue)
            XCTAssertFalse(isValid(range.lowerBound - 0.001, metric.rawValue), metric.rawValue)
            XCTAssertFalse(isValid(range.upperBound + 0.001, metric.rawValue), metric.rawValue)
            XCTAssertFalse(isValid(-1, metric.rawValue), metric.rawValue)
            // Gerundet auf drei Stellen, so wie es hochgeht.
            XCTAssertTrue(isValid(range.upperBound + 0.0001, metric.rawValue), metric.rawValue)
        }
        XCTAssertFalse(isValid(0, "water"))
        XCTAssertFalse(HabitSyncRules.isValidTarget(nil, metric: "steps"))
    }

    func testCompletionRulesMatchTheDatabase() {
        let habit = UUID()
        // 23:30 in UTC am 18.: In UTC+14 ist schon der 19.
        let now = PlainDay.utc.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 23, minute: 30))!
        func isValid(_ day: String, id: UUID? = nil) -> Bool {
            HabitSyncRules.isValidCompletion([
                "id": SyncFormat.value(id ?? HabitCompletion.stableID(habitID: habit, day: day)),
                "habit_id": SyncFormat.value(habit), "day": .string(day), "completed_at": SyncFormat.timestamp(now),
            ], now: now)
        }
        XCTAssertTrue(isValid("2000-01-01"))
        XCTAssertFalse(isValid("1999-12-31"))
        XCTAssertTrue(isValid("2026-12-19"))
        XCTAssertFalse(isValid("2026-12-20"))
        XCTAssertFalse(isValid("2026-02-30"))
        XCTAssertFalse(isValid("2026-12-18", id: UUID()), "nur die feste ID")
    }

    // MARK: Abmelden

    func testSignOutRemovesOnlyWhatTheServerHas() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let synced = try makeHabit("Abgeglichen", on: first)
        let pending = try makeHabit("Neuer Haken", on: first)
        try setDone(true, synced.id, on: first)
        try setDone(true, pending.id, daysAgo: 1, on: first)
        try await first.sync()
        try setDone(true, pending.id, on: first)
        try makeHabit("Nur hier", on: first)

        let state = state(of: first)
        // Abgleich ausgeschaltet: nichts wird entfernt.
        var disabled = state
        disabled.habitsEnabled = false
        XCTAssertEqual(try SyncLocalStore.removeSyncedHabits(known: disabled, in: first.context), 0)

        XCTAssertEqual(try SyncLocalStore.removeSyncedHabits(known: state, in: first.context), 1)
        try first.context.save()
        XCTAssertEqual(try habits(on: first).map(\.name), ["Neuer Haken", "Nur hier"])
        XCTAssertEqual(try completions(on: first).map(\.habitID), [pending.id, pending.id])
        XCTAssertEqual(server.liveIDs(.habits).count, 2, "auf dem Server bleibt alles")
    }

    // MARK: Messung

    func testManyCompletionsStayFast() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        for number in 0 ..< 20 {
            let habit = Habit(name: "Gewohnheit \(number)")
            first.context.insert(habit)
            for offset in 0 ..< 1000 {
                first.context.insert(HabitCompletion(habitID: habit.id, day: day(-offset)))
            }
        }
        try first.context.save()
        let clock = ContinuousClock()
        let read = try clock.measure { _ = try SyncLocalStore.rows(of: .habitCompletions, in: first.context) }
        let upload = try await clock.measure { try await first.sync() }
        let echo = try await clock.measure { _ = try await first.sync() }
        try setDone(false, try habits(on: first)[0].id, on: first)
        let single = try await clock.measure { _ = try await first.sync() }
        let again = try await clock.measure { _ = try await first.sync() }
        let quiet = try await clock.measure { _ = try await first.sync(localChanges: false) }
        print("Messung Gewohnheiten (20.000 Abschlüsse): lesen \(read), hochladen \(upload), eigene zurück \(echo), "
            + "ein Haken zurück \(single), vergleichen ohne Änderung \(again), ruhiger Lauf \(quiet)")
        XCTAssertEqual(server.liveIDs(.habitCompletions).count, 19999)
    }
}
#endif
