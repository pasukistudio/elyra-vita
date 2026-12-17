#if DEBUG
import SwiftData
import XCTest
@testable import Elyra_Vita

// MARK: - Regeln und Texte

/// Mehrere Wochentage je Aufgabe, wie die Datenbank sie rechnet
/// (supabase/migrations/20261217100000_multiple_weekdays.sql).
@MainActor
final class MultipleWeekdaysRulesTests: XCTestCase {
    // 2026-12-14 ist ein Montag, 2026-12-19 ein Samstag.
    private let moDoSa = WeekdayMask.of([1, 4, 6])

    func testMaskMatchesTheDatabase() {
        XCTAssertEqual(WeekdayMask.bit(1), 1)
        XCTAssertEqual(WeekdayMask.bit(7), 64)
        XCTAssertEqual(WeekdayMask.bit(0), 0)
        XCTAssertEqual(moDoSa, 41)
        XCTAssertEqual(WeekdayMask.days(moDoSa), [1, 4, 6])
        XCTAssertEqual(WeekdayMask.first(WeekdayMask.of([6, 2])), 2)
        XCTAssertFalse(WeekdayMask.isValid(0))
        XCTAssertFalse(WeekdayMask.isValid(128))
        XCTAssertTrue(WeekdayMask.isValid(WeekdayMask.all))
        XCTAssertTrue(WeekdayMask.contains(moDoSa, day: "2026-12-17"))
        XCTAssertFalse(WeekdayMask.contains(moDoSa, day: "2026-12-15"))
    }

    func testFirstDueIsTheNextChosenDay() {
        XCTAssertEqual(TodoRecurrenceRules.firstDue(recurrence: .weekly, weekdays: moDoSa, today: "2026-12-14"), "2026-12-14")
        XCTAssertEqual(TodoRecurrenceRules.firstDue(recurrence: .weekly, weekdays: moDoSa, today: "2026-12-15"), "2026-12-17")
        XCTAssertEqual(TodoRecurrenceRules.firstDue(recurrence: .weekly, weekdays: moDoSa, today: "2026-12-20"), "2026-12-21")
    }

    func testFollowingIsTheNextChosenDayAfterCompleting() {
        func following(_ due: String, _ done: String, _ mask: Int) -> String? {
            TodoRecurrenceRules.following(recurrence: .weekly, intervalDays: 1, weekdays: mask, nextDue: due, doneOn: done)
        }
        XCTAssertEqual(following("2026-12-14", "2026-12-14", moDoSa), "2026-12-17")
        XCTAssertEqual(following("2026-12-17", "2026-12-16", moDoSa), "2026-12-19", "früher abgehakt: ab der Fälligkeit")
        XCTAssertEqual(following("2026-12-19", "2026-12-19", moDoSa), "2026-12-21")
        // Verpasst: Die Runde vom Montag am Dienstag abgehakt, der Dienstag zählt nicht extra.
        XCTAssertEqual(following("2026-12-14", "2026-12-15", WeekdayMask.of([1, 2])), "2026-12-21")
        XCTAssertEqual(following("2026-12-14", "2026-12-14", WeekdayMask.all), "2026-12-15")
    }

    /// Einen Tag früher nur, wenn der Tag davor kein gewählter Tag ist (wie Mo und Di).
    func testEarlyOnlyWhenTheDayBeforeIsFree() {
        let moDi = WeekdayMask.of([1, 2])
        // Montag früh am Sonntag: geht.
        XCTAssertEqual(TodoRecurrenceRules.earliestDay(recurrence: .weekly, intervalDays: 1, weekdays: moDi, nextDue: "2026-12-14"), "2026-12-13")
        // Dienstag nicht schon am Montag, der selbst eine Runde ist.
        XCTAssertEqual(TodoRecurrenceRules.earliestDay(recurrence: .weekly, intervalDays: 1, weekdays: moDi, nextDue: "2026-12-15"), "2026-12-15")
        XCTAssertFalse(TodoRecurrenceRules.canComplete(recurrence: .weekly, intervalDays: 1, weekdays: moDi, nextDue: "2026-12-15", today: "2026-12-14"))
        // Mo, Do, Sa: Donnerstag schon am Mittwoch.
        XCTAssertTrue(TodoRecurrenceRules.canComplete(recurrence: .weekly, intervalDays: 1, weekdays: moDoSa, nextDue: "2026-12-17", today: "2026-12-16"))
        // Jeden Tag: nie früher.
        XCTAssertFalse(TodoRecurrenceRules.canComplete(recurrence: .weekly, intervalDays: 1, weekdays: WeekdayMask.all, nextDue: "2026-12-15", today: "2026-12-14"))
    }

    /// Ein Haken je Aufgabe und Tag: nach dem Haken von heute erst morgen wieder.
    func testOneTickPerDay() {
        let mo = WeekdayMask.of([1, 3])
        // Mo erledigt, Mi fällig; Dienstag wäre früh, aber heute (Di) wurde schon abgehakt.
        XCTAssertEqual(TodoRecurrenceRules.earliestDay(recurrence: .weekly, intervalDays: 1, weekdays: mo,
                                                       nextDue: "2026-12-16", lastDoneOn: "2026-12-15"), "2026-12-16")
        XCTAssertTrue(TodoRecurrenceRules.canComplete(recurrence: .weekly, intervalDays: 1, weekdays: mo,
                                                      nextDue: "2026-12-16", today: "2026-12-15", lastDoneOn: "2026-12-14"))
        XCTAssertFalse(TodoRecurrenceRules.canComplete(recurrence: .weekly, intervalDays: 1, weekdays: mo,
                                                       nextDue: "2026-12-16", today: "2026-12-15", lastDoneOn: "2026-12-15"))
    }

    func testUpcomingDaysForReminders() {
        XCTAssertEqual(TodoRecurrenceRules.upcomingDays(recurrence: .weekly, weekdays: moDoSa, nextDue: "2026-12-14", through: "2026-12-20"),
                       ["2026-12-14", "2026-12-17", "2026-12-19"])
        XCTAssertEqual(TodoRecurrenceRules.upcomingDays(recurrence: .interval, weekdays: 0, nextDue: "2026-12-14", through: "2026-12-20"),
                       ["2026-12-14"])
    }

    func testTexts() {
        XCTAssertEqual(ChoreFormat.schedule(recurrence: .weekly, weekdays: moDoSa, intervalDays: 1), "Mo, Do und Sa")
        XCTAssertEqual(ChoreFormat.schedule(recurrence: .weekly, weekdays: WeekdayMask.of([1, 4]), intervalDays: 1), "Mo und Do")
        XCTAssertEqual(ChoreFormat.schedule(recurrence: .weekly, weekdays: WeekdayMask.of([6]), intervalDays: 1), "Jeden Samstag")
        XCTAssertEqual(ChoreFormat.schedule(recurrence: .weekly, weekdays: WeekdayMask.all, intervalDays: 1), "Jeden Tag")
        XCTAssertEqual(ChoreFormat.schedule(recurrence: .weekly, weekdays: WeekdayMask.of([7, 1]), intervalDays: 1), "Mo und So")
        XCTAssertEqual(ChoreFormat.schedule(recurrence: .weekly, weekdays: moDoSa, intervalDays: 1, wide: true),
                       "Montag, Donnerstag und Samstag")
    }

    func testScheduleKeepsWeekdayAsFirstChosenDay() {
        let task = TodoTask(listID: UUID(), title: "Wäsche")
        task.updateSchedule(recurrence: .weekly, weekdays: WeekdayMask.of([6, 4]), intervalDays: 1, points: 2,
                            reminderMinutes: nil, today: "2026-12-14")
        XCTAssertEqual(task.weekday, 4)
        XCTAssertEqual(task.weekdays, WeekdayMask.of([4, 6]))
        XCTAssertEqual(task.nextDue, "2026-12-17")

        // Der Server rückt vor; Punkte ändern lässt die Fälligkeit, neue Tage nicht.
        task.nextDue = "2026-12-19"
        task.updateSchedule(recurrence: .weekly, weekdays: WeekdayMask.of([4, 6]), intervalDays: 1, points: 5,
                            reminderMinutes: nil, today: "2026-12-18")
        XCTAssertEqual(task.nextDue, "2026-12-19")
        task.updateSchedule(recurrence: .weekly, weekdays: WeekdayMask.of([4, 5, 6]), intervalDays: 1, points: 5,
                            reminderMinutes: nil, today: "2026-12-18")
        XCTAssertEqual(task.nextDue, "2026-12-18", "neue Auswahl, gleicher erster Tag: neuer Plan")
        XCTAssertEqual(task.weekday, 4)

        // Leere Auswahl gibt es nicht.
        task.updateSchedule(recurrence: .weekly, weekdays: 0, intervalDays: 1, points: 5, reminderMinutes: nil, today: "2026-12-18")
        XCTAssertEqual(task.weekdays, WeekdayMask.bit(1))
        task.updateSchedule(recurrence: .interval, weekdays: moDoSa, intervalDays: 3, points: 5, reminderMinutes: nil, today: "2026-12-18")
        XCTAssertEqual(task.weekdays, 0)
        XCTAssertNil(task.weekday)
    }

    /// Stand vor den mehreren Tagen: ohne eigene Auswahl gilt der eine Wochentag.
    func testTaskWithoutMaskUsesItsWeekday() {
        let task = TodoTask(listID: UUID(), title: "Bad")
        task.recurrence = .weekly
        task.weekday = 6
        XCTAssertEqual(task.weekdaysMask, 0)
        XCTAssertEqual(task.weekdays, 32)
        XCTAssertEqual(ChoreFormat.schedule(of: task), "Jeden Samstag")
    }

    func testUploadValidationChecksTheMask() {
        var row: SyncRow = [
            "recurrence": .string("weekly"), "interval_days": .int(1), "weekday": .int(1), "weekdays": .int(41),
            "points": .int(3), "next_due": .string("2026-12-19"), "reminder_minutes": .null,
        ]
        XCTAssertTrue(TodoRecurrenceRules.isValidTaskRow(row))
        row["weekday"] = .int(4)
        XCTAssertFalse(TodoRecurrenceRules.isValidTaskRow(row), "weekday muss der erste gewählte Tag sein")
        row["weekday"] = .int(1); row["weekdays"] = .int(128)
        XCTAssertFalse(TodoRecurrenceRules.isValidTaskRow(row))
        row["weekdays"] = .null
        XCTAssertTrue(TodoRecurrenceRules.isValidTaskRow(row))
    }

    // MARK: Erinnerungen, Heute dran, Uhr

    func testRemindersForEachChosenDayOfTheComingWeek() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 10))!
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        let task = TodoTask(listID: list.id, title: "Wäsche")
        task.updateSchedule(recurrence: .weekly, weekdays: moDoSa, intervalDays: 1, points: 3, reminderMinutes: 18 * 60, today: "2026-12-14")
        let early = TaskCompletion(householdID: UUID(), listID: list.id, taskID: task.id)
        early.dueOn = "2026-12-19"

        let planned = ChoreReminders.plan(tasks: [task], lists: [list], completions: [early], now: now, calendar: calendar)
        XCTAssertEqual(planned.map(\.day), ["2026-12-14", "2026-12-17"])
        XCTAssertEqual(planned.first?.date, calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 18)))
        XCTAssertEqual(planned.last?.body, "Wäsche ist fällig (3 Punkte)")
    }

    func testTodayGroupingAndWatchWithBackToBackDays() throws {
        let context = ModelContext(try TestStore.inMemory())
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        context.insert(list)
        let task = TodoTask(listID: list.id, title: "Küche")
        // Mo und Di; Montag ist erledigt, der Server hat Dienstag gesetzt.
        task.updateSchedule(recurrence: .weekly, weekdays: WeekdayMask.of([1, 2]), intervalDays: 1, points: 2,
                            reminderMinutes: nil, today: "2026-12-14")
        task.nextDue = "2026-12-15"
        context.insert(task)
        let done = TaskCompletion(householdID: UUID(), listID: list.id, taskID: task.id)
        done.dueOn = "2026-12-14"
        done.doneOn = "2026-12-14"
        context.insert(done)
        try context.save()

        let monday = ChoreDayGroups([task], in: list, completions: [done], today: "2026-12-14")
        XCTAssertTrue(monday.due.isEmpty, "Dienstag ist am Montag nicht heute dran")
        XCTAssertEqual(monday.doneToday.map(\.id), [task.id], "am Montag abgehakt")
        let tuesday = ChoreDayGroups([task], in: list, completions: [done], today: "2026-12-15")
        XCTAssertEqual(tuesday.due.map(\.id), [task.id])

        // Die Uhr bekommt den frühesten Tag, den der Server annimmt: nicht am Montag.
        let item = try XCTUnwrap(WatchListIntake.choreItems([task], completions: [done], today: "2026-12-14").first)
        XCTAssertEqual(item.earliest, "2026-12-15")
    }
}

// MARK: - Abgleich mit älteren App-Ständen und Servern

@MainActor
final class MultipleWeekdaysSyncTests: XCTestCase {
    private let anna = UUID()
    private let household = UUID()
    private let today = PlainDay.string(from: .now)
    private let moDoSa = WeekdayMask.of([1, 4, 6])

    private func state(of device: Device) -> SyncState {
        device.engine.store.load()
    }

    private func serverRow(_ server: FakeSyncBackend, _ task: TodoTask) throws -> SyncRow {
        try XCTUnwrap(server.tables[.todoTasks]?[SyncFormat.key(task.id)])
    }

    /// Server mit Haushaltspunkten, aber ohne mehrere Wochentage; zwei Geräte
    /// desselben Kontos mit einer Aufgabe „jeden Samstag“.
    private func twoDevicesBeforeTheMigration() async throws -> (FakeSyncBackend, Device, Device, TodoTask) {
        let server = FakeSyncBackend()
        server.supportsWeekdays = false
        let a = try Device(backend: server, user: anna)
        let b = try Device(backend: server, user: anna)
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        a.context.insert(list)
        let task = TodoTask(listID: list.id, title: "Wäsche")
        task.updateSchedule(recurrence: .weekly, weekday: 6, intervalDays: 1, points: 3, reminderMinutes: nil, today: today)
        a.context.insert(task)
        try a.context.save()
        try await a.sync()
        try await b.sync()
        return (server, a, b, task)
    }

    func testWithoutServerSupportEverythingStaysAsBefore() async throws {
        let (server, a, b, task) = try await twoDevicesBeforeTheMigration()
        XCTAssertEqual(state(of: a).format, 1)
        XCTAssertFalse(state(of: a).includesWeekdays)
        XCTAssertNil(try serverRow(server, task)["weekdays"], "Die Spalte geht nicht an einen Server ohne sie")
        XCTAssertEqual(try b.tasks().first?.weekday, 6)
        let again = try await a.sync()
        XCTAssertEqual(again, SyncReport())
    }

    /// Ohne die Spalte zählt nur der eine Wochentag, auch wenn ihn ein anderes Gerät ändert.
    func testWithoutServerSupportAWeekdayChangeFromElsewhereIsTaken() async throws {
        let (_, a, b, _) = try await twoDevicesBeforeTheMigration()
        try XCTUnwrap(b.tasks().first)
            .updateSchedule(recurrence: .weekly, weekdays: WeekdayMask.bit(3), intervalDays: 1, points: 3, reminderMinutes: nil, today: today)
        try b.context.save()
        try await b.sync()
        try await a.sync()
        let mine = try XCTUnwrap(a.tasks().first)
        XCTAssertEqual(mine.weekday, 3)
        XCTAssertEqual(mine.weekdays, WeekdayMask.bit(3))
        XCTAssertEqual(ChoreFormat.schedule(of: mine), "Jeden Mittwoch")
    }

    /// Nach dem Update der App und der Migration: Nichts geht fälschlich hoch,
    /// die Auswahl vom anderen Gerät kommt an.
    func testUpgradeUploadsNothingAndTakesTheServersChoice() async throws {
        let (server, a, b, task) = try await twoDevicesBeforeTheMigration()
        server.supportsWeekdays = true
        XCTAssertEqual(try serverRow(server, task).int("weekdays"), 32, "Migration: der eine Tag als Auswahl")

        let first = try await b.sync()
        XCTAssertEqual(first.uploaded, 0, "Beim Umstieg darf nichts hochgehen")
        XCTAssertTrue(state(of: b).includesWeekdays)
        let mine = try XCTUnwrap(b.tasks().first)
        XCTAssertEqual(mine.weekdaysMask, 32)
        mine.updateSchedule(recurrence: .weekly, weekdays: moDoSa, intervalDays: 1, points: 3, reminderMinutes: nil, today: today)
        try b.context.save()
        let upload = try await b.sync()
        XCTAssertEqual(upload.uploaded, 1)
        XCTAssertEqual(try serverRow(server, task).int("weekdays"), moDoSa)
        XCTAssertEqual(try serverRow(server, task).int("weekday"), 1)

        let report = try await a.sync()
        XCTAssertEqual(report.uploaded, 0)
        let copy = try XCTUnwrap(a.tasks().first)
        XCTAssertEqual(copy.weekdays, moDoSa)
        XCTAssertEqual(copy.weekday, 1)
        XCTAssertEqual(ChoreFormat.schedule(of: copy), "Mo, Do und Sa")
        let quiet = try await a.sync()
        XCTAssertEqual(quiet, SyncReport())
    }

    /// Vor dem Umstieg hier geändert (nur der Titel): Die Änderung geht hoch,
    /// die Auswahl der anderen bleibt.
    func testPendingEditFromBeforeTheUpgradeKeepsTheChoice() async throws {
        let (server, a, b, task) = try await twoDevicesBeforeTheMigration()
        try XCTUnwrap(a.tasks().first).update(title: "Wäsche waschen")
        try a.context.save()

        server.supportsWeekdays = true
        try await b.sync()
        try XCTUnwrap(b.tasks().first)
            .updateSchedule(recurrence: .weekly, weekdays: moDoSa, intervalDays: 1, points: 3, reminderMinutes: nil, today: today)
        try b.context.save()
        try await b.sync()

        let report = try await a.sync()
        XCTAssertEqual(report.uploaded, 1)
        let row = try serverRow(server, task)
        XCTAssertEqual(row.string("title"), "Wäsche waschen")
        XCTAssertEqual(row.int("weekdays"), moDoSa)
        XCTAssertEqual(try a.tasks().first?.weekdays, moDoSa)
        XCTAssertTrue(state(of: a).pendingWeekdaysMerge.isEmpty)
    }

    /// Vor dem Umstieg hier den Wochentag geändert: Wie bei einer älteren App
    /// gilt danach nur noch dieser eine Tag, und beide Geräte sind sich einig.
    func testPendingWeekdayChangeFromBeforeTheUpgradeWinsAsOneDay() async throws {
        let (server, a, b, task) = try await twoDevicesBeforeTheMigration()
        try XCTUnwrap(a.tasks().first)
            .updateSchedule(recurrence: .weekly, weekday: 3, intervalDays: 1, points: 3, reminderMinutes: nil, today: today)
        try a.context.save()

        server.supportsWeekdays = true
        try await b.sync()
        try XCTUnwrap(b.tasks().first)
            .updateSchedule(recurrence: .weekly, weekdays: moDoSa, intervalDays: 1, points: 3, reminderMinutes: nil, today: today)
        try b.context.save()
        try await b.sync()

        try await a.sync()
        let row = try serverRow(server, task)
        XCTAssertEqual(row.int("weekday"), 3)
        XCTAssertEqual(row.int("weekdays"), WeekdayMask.bit(3))
        try await b.sync()
        XCTAssertEqual(try b.tasks().first?.weekdays, WeekdayMask.bit(3))
        XCTAssertEqual(try a.tasks().first?.weekdays, WeekdayMask.bit(3))
    }

    /// Eine ältere App lädt die ganze Zeile ohne `weekdays` hoch.
    private func oldAppUpload(_ server: FakeSyncBackend, _ task: TodoTask, change: (inout SyncRow) -> Void) async throws {
        var row = try serverRow(server, task).filter { !["weekdays", "change_seq", "updated_at", "deleted_at"].contains($0.key) }
        change(&row)
        try await server.backend(for: anna).upsert([row], into: .todoTasks)
    }

    func testOldAppKeepsTheChoiceUnlessItChangesTheWeekday() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: anna)
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        device.context.insert(list)
        let task = TodoTask(listID: list.id, title: "Bad")
        task.updateSchedule(recurrence: .weekly, weekdays: moDoSa, intervalDays: 1, points: 2, reminderMinutes: nil, today: today)
        device.context.insert(task)
        try device.context.save()
        try await device.sync()
        XCTAssertEqual(try serverRow(server, task).int("weekday"), 1, "ältere Apps sehen den ersten Tag")

        // Ältere App ändert nur den Titel (und schickt den Wochentag unverändert mit).
        try await oldAppUpload(server, task) { $0["title"] = .string("Bad putzen") }
        XCTAssertEqual(try serverRow(server, task).int("weekdays"), moDoSa)
        let received = try await device.sync()
        XCTAssertEqual(received.uploaded, 0)
        XCTAssertEqual(task.title, "Bad putzen")
        XCTAssertEqual(task.weekdays, moDoSa)

        // Ältere App wählt einen anderen Tag: nur noch dieser.
        let wednesday = TodoRecurrenceRules.firstDue(recurrence: .weekly, weekday: 3, today: today) ?? today
        try await oldAppUpload(server, task) {
            $0["weekday"] = .int(3)
            $0["next_due"] = .string(wednesday)
        }
        try await device.sync()
        XCTAssertEqual(task.weekdays, WeekdayMask.bit(3))
        XCTAssertEqual(task.nextDue, wednesday)
        XCTAssertEqual(ChoreFormat.schedule(of: task), "Jeden Mittwoch")
        let quiet = try await device.sync()
        XCTAssertEqual(quiet.uploaded, 0)
    }

    // MARK: Abhaken

    func testCompletingMovesToTheNextChosenDayAndOnlyOncePerDay() async throws {
        let server = FakeSyncBackend()
        server.addMember(anna, to: household)
        let a = try Device(backend: server, user: anna)
        try await a.sync()
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        let task = TodoTask(listID: list.id, title: "Küche")
        let tomorrow = try XCTUnwrap(PlainDay.adding(1, to: today))
        let mask = WeekdayMask.bit(PlainDay.isoWeekday(of: today) ?? 1) | WeekdayMask.bit(PlainDay.isoWeekday(of: tomorrow) ?? 2)
        task.updateSchedule(recurrence: .weekly, weekdays: mask, intervalDays: 1, points: 2, reminderMinutes: nil, today: today)
        for (table, row) in [(SyncTable.todoLists, try XCTUnwrap(SyncLocalStore.rowsInMemory(list))),
                             (SyncTable.todoTasks, try XCTUnwrap(SyncLocalStore.rowsInMemory(task)))] {
            var stored = row
            stored["household_id"] = .string(SyncFormat.key(household))
            stored["deleted_at"] = .null
            stored["change_seq"] = .int(server.nextSeq(household))
            let id = try XCTUnwrap(row.string("id"))
            server.tables[table, default: [:]][id] = stored
            server.owners["\(table.rawValue)/\(id)"] = anna
        }
        try await a.sync()
        let mine = try XCTUnwrap(a.tasks().first)
        XCTAssertEqual(mine.weekdays, mask)

        let backend = FakeChoreBackend(server: server, user: anna, today: today)
        let actions = ChoreActions(backend: backend, isSignedIn: { true }) {}
        let done = await actions.complete(mine, in: a.context)
        XCTAssertTrue(done)
        try await a.sync()
        XCTAssertEqual(mine.nextDue, tomorrow)

        // Morgen ist schon dran, aber heute gibt es keinen zweiten Haken: Die App
        // sagt es, ohne den Server zu fragen.
        let calls = backend.calls
        let again = await actions.complete(mine, in: a.context)
        XCTAssertFalse(again)
        XCTAssertEqual(backend.calls, calls)
        XCTAssertEqual(actions.errorMessage, "Noch nicht fällig. Abhaken geht ab morgen")
    }
}

// MARK: - Schema V6 nach V7

@MainActor
final class MultipleWeekdaysSchemaTests: XCTestCase {
    func testV6StoreMigratesToV7WithItsOneWeekday() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("v7-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("v6.store")

        let schema = Schema(versionedSchema: AppSchemaV6.self)
        do {
            let container = try ModelContainer(
                for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)]
            )
            let context = ModelContext(container)
            let list = TodoList(name: "Haushalt")
            list.countsPoints = true
            context.insert(list)
            let laundry = AppSchemaV6.TodoTask(listID: list.id, title: "Wäsche")
            laundry.recurrenceRawValue = "weekly"
            laundry.weekday = 6
            laundry.points = 3
            laundry.nextDue = "2026-12-19"
            laundry.reminderMinutes = 540
            context.insert(laundry)
            let towels = AppSchemaV6.TodoTask(listID: list.id, title: "Handtücher")
            towels.recurrenceRawValue = "interval"
            towels.intervalDays = 2
            towels.nextDue = "2026-12-14"
            context.insert(towels)
            context.insert(AppSchemaV6.TodoTask(listID: list.id, title: "Einmalig"))
            context.insert(Habit(name: "Lesen"))
            try context.save()
        }

        let container = try AppModelContainer.make(storeURL: url, inMemory: false)
        let context = ModelContext(container)
        let tasks = try context.fetch(FetchDescriptor<TodoTask>())
        XCTAssertEqual(tasks.count, 3)
        XCTAssertTrue(tasks.allSatisfy { $0.weekdaysMask == 0 })
        let laundry = try XCTUnwrap(tasks.first { $0.title == "Wäsche" })
        XCTAssertEqual(laundry.weekday, 6)
        XCTAssertEqual(laundry.weekdays, 32)
        XCTAssertEqual(laundry.nextDue, "2026-12-19")
        XCTAssertEqual(laundry.reminderMinutes, 540)
        XCTAssertEqual(tasks.first { $0.title == "Handtücher" }?.weekdays, 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Habit>()), 1)

        // Zeile wie vor dem Update: ohne die neue Spalte unverändert (Fingerabdruck bleibt).
        let row = try XCTUnwrap(SyncLocalStore.rows(of: .todoTasks, in: context, format: 1)[SyncFormat.key(laundry.id)])
        XCTAssertNil(row["weekdays"])
        XCTAssertEqual(row.int("weekday"), 6)

        laundry.updateSchedule(recurrence: .weekly, weekdays: WeekdayMask.of([1, 4, 6]), intervalDays: 1, points: 3,
                               reminderMinutes: 540, today: "2026-12-14")
        try context.save()
        let again = ModelContext(try AppModelContainer.make(storeURL: url, inMemory: false))
        let reloaded = try XCTUnwrap(try again.fetch(FetchDescriptor<TodoTask>()).first { $0.title == "Wäsche" })
        XCTAssertEqual(reloaded.weekdaysMask, 41)
        XCTAssertEqual(reloaded.weekday, 1)
    }
}
#endif
