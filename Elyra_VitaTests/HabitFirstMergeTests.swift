#if DEBUG
import SwiftData
import XCTest
@testable import Elyra_Vita

/// Erster Abgleich der Gewohnheiten ohne Duplikate (#27, Schritt 4): zwei Geräte
/// desselben Kontos, auf denen vorher getrennt Gewohnheiten angelegt wurden.
@MainActor
final class HabitFirstMergeTests: XCTestCase {
    private let user = UUID()

    // MARK: Helfer

    private func makeDevice(_ server: FakeSyncBackend) throws -> Device {
        let device = try Device(backend: server, user: user)
        device.syncsHabits = true
        return device
    }

    /// `doneDaysAgo`: an welchen Tagen vor heute abgehakt ist.
    @discardableResult
    private func habit(
        _ name: String, _ recurrence: HabitRecurrence = .daily, doneDaysAgo: [Int] = [], on device: Device,
        configure: (Habit) -> Void = { _ in }
    ) throws -> Habit {
        let habit = Habit(name: name, recurrence: recurrence)
        habit.name = name
        configure(habit)
        device.context.insert(habit)
        for offset in doneDaysAgo {
            device.context.insert(HabitCompletion(habitID: habit.id, day: day(-offset)))
        }
        try device.context.save()
        return habit
    }

    private func day(_ offset: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: .now)) ?? .now
    }

    private func habits(on device: Device) throws -> [Habit] {
        try device.context.fetch(FetchDescriptor<Habit>(sortBy: [SortDescriptor(\.name), SortDescriptor(\.createdAt)]))
    }

    private func completions(on device: Device) throws -> [HabitCompletion] {
        try device.context.fetch(FetchDescriptor<HabitCompletion>())
    }

    /// Abgehakte Tage einer Gewohnheit als Abstand zu heute, jeder Abschluss einzeln.
    private func doneDaysAgo(_ habitID: UUID, on device: Device) throws -> [Int] {
        try completions(on: device).filter { $0.habitID == habitID }
            .map { Calendar.current.dateComponents([.day], from: $0.calendarDay(), to: day(0)).day ?? -1 }.sorted()
    }

    private func store(of device: Device) -> SyncStateStore {
        SyncStateStore(user: device.user, directory: device.stateDirectory)
    }

    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    /// Beide Geräte sind ruhig und zeigen dasselbe wie der Server.
    private func assertSettled(_ devices: [Device], _ server: FakeSyncBackend, line: UInt = #line) async throws {
        // Zwei Runden: Was das letzte Gerät hochlädt, holt das erste erst danach.
        for device in devices + devices { try await device.sync() }
        for device in devices {
            let quiet = try await device.sync()
            XCTAssertEqual(quiet, SyncReport(), line: line)
            XCTAssertEqual(Set(try habits(on: device).map { SyncFormat.key($0.id) }), server.liveIDs(.habits), line: line)
            let ids = try completions(on: device).map { SyncFormat.key($0.id) }
            XCTAssertEqual(ids.sorted(), server.liveIDs(.habitCompletions).sorted(), line: line)
            XCTAssertTrue(try completions(on: device).allSatisfy { $0.id == $0.expectedID() }, line: line)
        }
    }

    // MARK: Gleiche werden eins

    func testSameHabitOnTwoDevicesBecomesOneAndKeepsAllDays() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let original = try habit("Lesen", doneDaysAgo: [0, 1, 4], on: first)
        try habit(" LESEN", doneDaysAgo: [1, 2, 3], on: second)
        try await first.sync()
        XCTAssertEqual(first.habitChangeCalls, 0)

        let report = try await second.sync()
        XCTAssertEqual(report.merged, 1)
        XCTAssertEqual(report.uploaded, 2, "nur die Tage, die der Server nicht hatte")
        XCTAssertEqual(report.deletedOnServer, 0)
        XCTAssertEqual(second.habitChangeCalls, 1)
        try await assertSettled([first, second], server)

        for device in [first, second] {
            let merged = try XCTUnwrap(habits(on: device).first)
            XCTAssertEqual(merged.id, original.id)
            XCTAssertEqual(merged.name, "Lesen")
            XCTAssertEqual(try doneDaysAgo(original.id, on: device), [0, 1, 2, 3, 4])
            XCTAssertEqual(merged.currentStreak(completionDays: try completions(on: device).map { $0.calendarDay() }), 5,
                           "die Haken beider Geräte schließen die Lücken")
        }
        XCTAssertEqual(server.tables[.habits]?.count, 1)
        XCTAssertEqual(second.habitChangeCalls, 1, "nur einmal")
    }

    func testAllSettingsComeFromTheServer() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        try habit("Gehen", on: first) {
            $0.timePreset = .evening
            $0.colorName = "blue"
            $0.symbolName = "figure.walk"
            $0.note = "Server"
            $0.autoMetricRaw = "steps"
            $0.autoTarget = 8000
            $0.pausesRaw = "2027-03-01/2027-03-05"
        }
        try habit("Gehen", on: second) {
            $0.timePreset = .noon
            $0.colorName = "red"
            $0.note = "Lokal"
            $0.autoMetricRaw = "steps"
            $0.autoTarget = 5000
            $0.pausesRaw = "2027-04-01/"
        }
        try await first.sync()
        let report = try await second.sync()
        XCTAssertEqual(report.uploaded, 0)
        let merged = try XCTUnwrap(habits(on: second).first)
        XCTAssertEqual(merged.timePreset, .evening)
        XCTAssertEqual(merged.reminderHour, 20)
        XCTAssertEqual(merged.colorName, "blue")
        XCTAssertEqual(merged.symbolName, "figure.walk")
        XCTAssertEqual(merged.note, "Server")
        XCTAssertEqual(merged.autoTarget, 8000)
        XCTAssertEqual(merged.pausesRaw, "2027-03-01/2027-03-05")
        try await assertSettled([first, second], server)
    }

    /// Auf A zurückgenommen, auf B (eigene Gewohnheit) erledigt: Der Tag gilt
    /// wieder, noch im selben Lauf, als dieselbe Zeile.
    func testDayTakenBackOnTheServerIsRevivedByTheLocalOne() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let original = try habit("Lesen", doneDaysAgo: [0, 1], on: first)
        try await first.sync()
        HabitCompletionStore.setDone(false, habit: original, day: day(-1), completions: try completions(on: first),
                                     in: first.context)
        try first.context.save()
        try await first.sync()
        XCTAssertEqual(server.liveIDs(.habitCompletions).count, 1)

        try habit("Lesen", doneDaysAgo: [1], on: second)
        let report = try await second.sync()
        XCTAssertEqual(report.uploaded, 1)
        XCTAssertEqual(server.liveIDs(.habitCompletions).count, 2)
        XCTAssertEqual(server.tables[.habitCompletions]?.count, 2, "dieselbe Zeile")
        try await assertSettled([first, second], server)
        XCTAssertEqual(try doneDaysAgo(original.id, on: first), [0, 1])
    }

    /// Alter Bestand: zufällige ID und zwei Abschlüsse am selben Tag.
    func testLegacyDuplicatesOfADayBecomeOne() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let original = try habit("Lesen", on: first)
        try await first.sync()
        let local = try habit("Lesen", on: second)
        for hour in [9, 7] {
            let completion = HabitCompletion(habitID: local.id, day: day(-1))
            completion.id = UUID()
            completion.completedAt = day(-1).addingTimeInterval(Double(hour) * 3600)
            second.context.insert(completion)
        }
        try second.context.save()
        try await second.sync()
        XCTAssertEqual(try doneDaysAgo(original.id, on: second), [1])
        XCTAssertEqual(try completions(on: second).first?.completedAt, day(-1).addingTimeInterval(7 * 3600))
        try await assertSettled([first, second], server)
    }

    // MARK: Was getrennt bleibt

    func testSimilarNamesStayBoth() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        try habit("Lesen", doneDaysAgo: [0], on: first)
        try habit("Lesen am Abend", doneDaysAgo: [0], on: second)
        try habit("Leser", on: second)
        try await first.sync()
        let report = try await second.sync()
        XCTAssertEqual(report.merged, 0)
        XCTAssertEqual(second.habitChangeCalls, 1, "eine Gewohnheit kam dazu")
        try await assertSettled([first, second], server)
        XCTAssertEqual(try habits(on: first).map(\.name), ["Lesen", "Lesen am Abend", "Leser"])
        XCTAssertEqual(try completions(on: first).count, 2)
    }

    func testSameNameWithAnotherRecurrenceStaysBoth() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        try habit("Sport", on: first)
        try habit("Baden", .weekly, on: first) { $0.targetCount = 2 }
        try habit("Gießen", .selectedDays, on: first) { $0.selectedWeekdaysMask = 2 }
        try habit("Miete", .monthDay, on: first) { $0.monthDay = 1 }
        try habit("Sport", .weekly, on: second)
        try habit("Baden", .weekly, on: second) { $0.targetCount = 3 }
        try habit("Gießen", .selectedDays, on: second) { $0.selectedWeekdaysMask = 4 }
        try habit("Miete", .monthDay, on: second) { $0.monthDay = 0 }
        try await first.sync()
        let report = try await second.sync()
        XCTAssertEqual(report.merged, 0)
        try await assertSettled([first, second], server)
        XCTAssertEqual(try habits(on: first).count, 8)
    }

    /// Angaben, die zur gewählten Wiederholung nicht gehören, trennen nicht.
    func testSignatureUsesOnlyWhatBelongsToTheRecurrence() {
        func signature(_ recurrence: HabitRecurrence, _ configure: (Habit) -> Void = { _ in }) -> String? {
            let habit = Habit(name: "Lesen", recurrence: recurrence)
            configure(habit)
            return HabitFirstMerge.signature(habit)
        }
        XCTAssertEqual(signature(.daily), signature(.daily) {
            $0.targetCount = 3
            $0.selectedWeekdaysMask = 5
            $0.monthDay = 9
        })
        XCTAssertNotEqual(signature(.weekly), signature(.monthly))
        XCTAssertNil(signature(.daily) { $0.name = "  " })
        XCTAssertNil(signature(.daily) { $0.isArchived = true })
        XCTAssertNil(signature(.daily) { $0.recurrenceRawValue = "unbekannt" })
    }

    func testArchivedHabitsAreNeverMerged() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        try habit("Lesen", on: first) { $0.isArchived = true }
        try habit("Sport", on: first)
        try habit("Lesen", on: second)
        try habit("Sport", on: second) { $0.isArchived = true }
        try await first.sync()
        let report = try await second.sync()
        XCTAssertEqual(report.merged, 0)
        try await assertSettled([first, second], server)
        XCTAssertEqual(try habits(on: first).map(\.name), ["Lesen", "Lesen", "Sport", "Sport"])
        XCTAssertEqual(try habits(on: first).filter(\.isArchived).count, 2)
    }

    func testEachServerHabitTakesAtMostOneLocalOne() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let original = try habit("Lesen", on: first)
        try await first.sync()
        try habit("Lesen", doneDaysAgo: [1], on: second) { $0.createdAt = self.day(-9) }
        let younger = try habit("Lesen", doneDaysAgo: [2], on: second)
        let report = try await second.sync()
        XCTAssertEqual(report.merged, 1)
        try await assertSettled([first, second], server)
        XCTAssertEqual(Set(try habits(on: first).map(\.id)), [original.id, younger.id])
        XCTAssertEqual(try doneDaysAgo(original.id, on: first), [1], "die ältere geht auf")
        XCTAssertEqual(try doneDaysAgo(younger.id, on: first), [2])
    }

    /// Später bewusst doppelt angelegt: Das Zusammenlegen läuft nur einmal.
    func testLaterDuplicatesAreLeftAlone() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        try habit("Lesen", on: first)
        try await first.sync()
        try habit("Lesen", on: first)
        let report = try await first.sync()
        XCTAssertEqual(report.merged, 0)
        XCTAssertEqual(server.liveIDs(.habits).count, 2)
    }

    func testHabitDeletedOnTheServerTakesNothing() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let original = try habit("Lesen", doneDaysAgo: [0], on: first)
        try await first.sync()
        try SyncLocalStore.deleteHabitRows(ids: [original.id], from: .habits, in: first.context)
        try first.context.save()
        try await first.sync()
        let local = try habit("Lesen", doneDaysAgo: [1], on: second)
        try await second.sync()
        try await assertSettled([first, second], server)
        XCTAssertEqual(try habits(on: first).map(\.id), [local.id])
    }

    func testHabitsOfAnotherAccountAreNotMerged() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let original = try habit("Lesen", on: first)
        try await first.sync()

        let shared = try Device(backend: server, user: UUID())
        shared.syncsHabits = true
        let foreign = try habit("Lesen", doneDaysAgo: [0], on: shared)
        try await shared.sync()
        shared.signIn(as: user)
        let report = try await shared.sync()
        XCTAssertEqual(report.merged, 0)
        XCTAssertEqual(Set(try habits(on: shared).map(\.id)), [original.id, foreign.id])
        XCTAssertEqual(try completions(on: shared).map(\.habitID), [foreign.id])
    }

    // MARK: Abbruch

    func testAbortWhileDownloadingMergesOnTheNextRun() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let original = try habit("Lesen", doneDaysAgo: [0], on: first)
        try await first.sync()
        try habit("Lesen", doneDaysAgo: [1], on: second)
        server.failRowsOnce = .habitCompletions
        do {
            try await second.sync()
            XCTFail("Abbruch erwartet")
        } catch {}
        XCTAssertFalse(store(of: second).load().habitsMerged, "nicht vor dem vollständigen Herunterladen")
        XCTAssertEqual(server.liveIDs(.habits).count, 1, "nichts hochgeladen")

        let report = try await second.sync()
        XCTAssertEqual(report.merged, 1)
        try await assertSettled([first, second], server)
        XCTAssertEqual(try doneDaysAgo(original.id, on: first), [0, 1])
    }

    /// Abgebrochen, nachdem die Paare feststanden, einmal vor und einmal nach
    /// dem Speichern der Gewohnheiten. Zwei gleiche lokale zeigen, dass die
    /// Server-Gewohnheit auch dann nur eine aufnimmt.
    func testAbortInTheMiddleEndsWithTheSameResult() async throws {
        for savedBeforeAbort in [false, true] {
            let server = FakeSyncBackend()
            let first = try makeDevice(server)
            let second = try makeDevice(server)
            let original = try habit("Lesen", doneDaysAgo: [0], on: first)
            try await first.sync()
            try habit("Lesen", doneDaysAgo: [0, 1], on: second) { $0.createdAt = self.day(-9) }
            let younger = try habit("Lesen", doneDaysAgo: [2], on: second)
            server.failRowsOnce = .habitCompletions
            _ = try? await second.sync()

            var state = store(of: second).load()
            let plan = try HabitFirstMerge.plan(state: state, in: second.context)
            XCTAssertEqual(plan.count, 1)
            state.habitMergePlan = plan
            try store(of: second).save(state)
            if savedBeforeAbort {
                let result = try HabitFirstMerge.apply(plan, state: state, in: second.context, defaults: second.defaults)
                XCTAssertEqual(result.habits, 1)
            }

            // Auch ohne neue lokale Änderung muss alles hochgehen.
            try await second.sync(localChanges: false)
            let after = store(of: second).load()
            XCTAssertTrue(after.habitsMerged)
            XCTAssertNil(after.habitMergePlan)
            try await assertSettled([first, second], server)
            XCTAssertEqual(Set(try habits(on: first).map(\.id)), [original.id, younger.id])
            XCTAssertEqual(try doneDaysAgo(original.id, on: first), [0, 1])
            XCTAssertEqual(try doneDaysAgo(younger.id, on: first), [2])
        }
    }

    func testPlannedPairThatNoLongerMatchesStaysApart() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        try habit("Lesen", on: first)
        try await first.sync()
        let local = try habit("Lesen", on: second)
        server.failRowsOnce = .habitCompletions
        _ = try? await second.sync()
        let state = store(of: second).load()
        let plan = try HabitFirstMerge.plan(state: state, in: second.context)
        local.name = "Vorlesen"
        XCTAssertEqual(try HabitFirstMerge.apply(plan, state: state, in: second.context, defaults: second.defaults),
                       HabitFirstMerge.Result())
        XCTAssertEqual(try habits(on: second).count, 2)
    }

    func testAbortWhileUploadingLosesNoDay() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let original = try habit("Lesen", doneDaysAgo: [0], on: first)
        try await first.sync()
        try habit("Lesen", doneDaysAgo: [1, 2, 3], on: second)
        server.failAfterUpserts = server.upsertedRows + 1
        do {
            try await second.sync()
            XCTFail("Abbruch erwartet")
        } catch {}
        XCTAssertEqual(second.habitChangeCalls, 1, "die Erinnerungen werden trotzdem neu geplant")
        server.failAfterUpserts = nil
        try await assertSettled([first, second], server)
        XCTAssertEqual(try doneDaysAgo(original.id, on: first), [0, 1, 2, 3])
    }

    func testStateOfAnEarlierVersionStillLoads() throws {
        let state = try JSONDecoder().decode(SyncState.self, from: Data(#"{"cursor": 7}"#.utf8))
        XCTAssertFalse(state.habitsMerged)
        XCTAssertNil(state.habitMergePlan)
    }

    // MARK: Tage und Zeitzonen

    /// In Tokio abgehakt, in Los Angeles zusammengelegt: Es zählt der Kalendertag.
    func testDaysStayTheSameInAnotherTimeZone() throws {
        let device = try makeDevice(FakeSyncBackend())
        let tokyo = calendar("Asia/Tokyo")
        for zone in ["America/Los_Angeles", "Europe/Berlin", "Asia/Kathmandu", "UTC", "Asia/Tokyo"] {
            let here = calendar(zone)
            try device.context.delete(model: Habit.self)
            try device.context.delete(model: HabitCompletion.self)
            let server = Habit(name: "Lesen")
            let local = Habit(name: "Lesen")
            device.context.insert(server)
            device.context.insert(local)
            func date(_ calendar: Calendar, _ day: Int) -> Date {
                calendar.date(from: DateComponents(year: 2026, month: 12, day: day))!
            }
            // Der 18. auf beiden Seiten, der 17. (Tokio) nur hier, der 19. nur auf dem Server.
            device.context.insert(HabitCompletion(habitID: server.id, day: date(here, 18), calendar: here))
            device.context.insert(HabitCompletion(habitID: server.id, day: date(here, 19), calendar: here))
            device.context.insert(HabitCompletion(habitID: local.id, day: date(tokyo, 18), calendar: tokyo))
            device.context.insert(HabitCompletion(habitID: local.id, day: date(tokyo, 17), calendar: tokyo))
            try device.context.save()
            var state = SyncState()
            state.fingerprints[SyncState.key(.habits, SyncFormat.key(server.id))] = "bekannt"

            let plan = try HabitFirstMerge.plan(state: state, in: device.context)
            let result = try HabitFirstMerge.apply(plan, state: state, in: device.context, calendar: here,
                                                   defaults: device.defaults)
            XCTAssertEqual(result.habits, 1, zone)
            let rows = try SyncLocalStore.habitRows(of: .habitCompletions, in: device.context, calendar: here)
            XCTAssertEqual(rows.values.compactMap { $0.string("day") }.sorted(),
                           ["2026-12-17", "2026-12-18", "2026-12-19"], zone)
            XCTAssertEqual(try completions(on: device).count, 3, zone)
            XCTAssertEqual(Set(try completions(on: device).map(\.id)), Set(["17", "18", "19"].map {
                HabitCompletion.stableID(habitID: server.id, day: "2026-12-\($0)")
            }), zone)
        }
    }

    // MARK: Erinnerungen, Uhr, Health

    func testRemindersFollowTheMergedHabit() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let original = try habit("Lesen", on: first) { $0.timePreset = .evening }
        try await first.sync()
        let oldID = try habit("Lesen", doneDaysAgo: [0], on: second) { $0.timePreset = .noon }.id
        try await second.sync()

        let habit = try XCTUnwrap(habits(on: second).first)
        let days = try completions(on: second).map { $0.calendarDay() }
        let morning = try XCTUnwrap(Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: .now))
        let requests = HabitNotificationService.requests(for: habit, completionDays: days, startDate: morning,
                                                         calendar: .current)
        XCTAssertFalse(requests.isEmpty)
        XCTAssertTrue(requests.allSatisfy { $0.request.identifier.hasPrefix("habit-\(original.id.uuidString)-day-") },
                      "heute ist hier schon erledigt")
        XCTAssertTrue(requests.allSatisfy { Calendar.current.component(.hour, from: $0.date) == 20 })

        // Eine noch angezeigte Erinnerung der alten gilt als erledigt.
        let delivered = [HabitNotificationService.DeliveredReminder(identifier: "alt", habitID: oldID.uuidString, date: .now)]
        XCTAssertEqual(HabitNotificationService.deliveredToRemove(delivered, completions: try completions(on: second),
                                                                  defaults: second.defaults), ["alt"])
    }

    func testOldIDsFromNotificationAndWatchStillCount() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let original = try habit("Lesen", on: first)
        try await first.sync()
        let oldID = try habit("Lesen", on: second).id
        try await second.sync()

        let outcome = try HabitNotificationActionHandler.complete(habitID: oldID, in: second.context, now: .now,
                                                                  defaults: second.defaults)
        XCTAssertEqual(outcome, .completed)
        XCTAssertEqual(try doneDaysAgo(original.id, on: second), [0])
        let request = WatchHabitRequest(habitID: oldID, day: day(0), isDone: false)
        XCTAssertTrue(WatchHabitIntake.apply(request, in: second.context, defaults: second.defaults))
        XCTAssertTrue(try completions(on: second).isEmpty)
        XCTAssertEqual(WatchHabitIntake.todayState(in: second.context).items.map(\.id), [original.id])

        // Eine unbekannte ID bleibt unbekannt.
        XCTAssertEqual(try HabitNotificationActionHandler.complete(habitID: UUID(), in: second.context, now: .now,
                                                                   defaults: second.defaults), .habitMissing)
    }

    /// Ein Blatt oder die Löschfrage zeigt noch die alte Gewohnheit, während sie zusammengelegt wird.
    func testOpenHabitLeadsToTheMergedOne() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let original = try habit("Lesen", on: first)
        try await first.sync()
        let open = try habit("Lesen", doneDaysAgo: [1], on: second)
        XCTAssertTrue(HabitMergeAliases.isLive(open))
        try await second.sync()

        XCTAssertFalse(HabitMergeAliases.isLive(open))
        XCTAssertEqual(try HabitMergeAliases.live(open, in: second.context, defaults: second.defaults)?.id, original.id)
        try HabitEditing.delete(open, in: second.context, defaults: second.defaults)
        XCTAssertTrue(try habits(on: second).isEmpty)
        XCTAssertTrue(try completions(on: second).isEmpty)
    }

    func testOpenHabitDeletedOnAnotherDeviceIsGone() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        try habit("Lesen", on: first)
        try await first.sync()
        try await second.sync()
        let open = try XCTUnwrap(try habits(on: second).first)
        try HabitEditing.delete(try XCTUnwrap(try habits(on: first).first), in: first.context, defaults: first.defaults)
        try await first.sync()
        try await second.sync()

        XCTAssertNil(try HabitMergeAliases.live(open, in: second.context, defaults: second.defaults))
        XCTAssertNoThrow(try HabitEditing.delete(open, in: second.context, defaults: second.defaults))
        XCTAssertTrue(try habits(on: second).isEmpty)
    }

    /// Heute hier zurückgenommen: Die Automatik hakt die gemeinsame nicht gleich wieder ab.
    func testHealthDayStateOfThisDeviceIsKept() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        func walk(on device: Device, paused: Date?, checked: Date?) throws {
            try habit("Gehen", on: device) {
                $0.autoMetricRaw = "steps"
                $0.autoTarget = 8000
                $0.autoPausedDay = paused
                $0.autoCheckedDay = checked
            }
        }
        try walk(on: first, paused: nil, checked: nil)
        try walk(on: second, paused: day(0), checked: day(-1))
        try await first.sync()
        try await second.sync()
        let merged = try XCTUnwrap(habits(on: second).first)
        XCTAssertTrue(merged.isAutoPaused(on: .now))
        XCTAssertTrue(merged.isAutoChecked(on: day(-1)))
        XCTAssertTrue(try HabitAutoCheck.apply(values: [.steps: 9000], in: second.context).isEmpty)
        try await assertSettled([first, second], server)
        XCTAssertFalse(try XCTUnwrap(habits(on: first).first).isAutoPaused(on: .now))
    }
}
#endif
