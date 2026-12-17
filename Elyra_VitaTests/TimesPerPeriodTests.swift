#if DEBUG
import SwiftData
import XCTest
@testable import Elyra_Vita

// MARK: - Regeln und Texte

/// Aufgaben „x-mal pro Woche/Monat“, wie die Datenbank sie rechnet
/// (supabase/migrations/20261218100000_times_per_period.sql).
@MainActor
final class TimesPerPeriodRulesTests: XCTestCase {
    // 2026-12-14 ist ein Montag, 2026-12-20 ein Sonntag.

    func testPeriodsRunMondayToSundayAndCalendarMonths() {
        XCTAssertEqual(ChorePeriod.start(of: "2026-12-31", recurrence: .perWeek), "2026-12-28")
        XCTAssertEqual(ChorePeriod.end(of: "2026-12-31", recurrence: .perWeek), "2027-01-03")
        XCTAssertEqual(ChorePeriod.start(of: "2027-01-03", recurrence: .perWeek), "2026-12-28")
        XCTAssertEqual(ChorePeriod.start(of: "2027-01-04", recurrence: .perWeek), "2027-01-04")
        XCTAssertEqual(ChorePeriod.start(of: "2026-12-16", recurrence: .perMonth), "2026-12-01")
        XCTAssertEqual(ChorePeriod.end(of: "2026-12-16", recurrence: .perMonth), "2026-12-31")
        XCTAssertEqual(ChorePeriod.end(of: "2027-02-10", recurrence: .perMonth), "2027-02-28")
        XCTAssertEqual(ChorePeriod.end(of: "2028-02-01", recurrence: .perMonth), "2028-02-29")
        XCTAssertNil(ChorePeriod.start(of: "2026-12-16", recurrence: .weekly))
    }

    private func count(_ recurrence: TodoRecurrence = .perWeek, times: Int, done: [String], today: String,
                       planStart: String? = nil) -> ChoreCount? {
        ChoreCount(recurrence: recurrence, times: times, planStart: planStart, doneOn: done, dueOn: done, today: today)
    }

    func testCountsOnlyTheCurrentPeriod() throws {
        // Montag der Vorwoche zählt nicht, Dienstag dieser Woche schon.
        let state = try XCTUnwrap(count(times: 2, done: ["2026-12-13", "2026-12-15"], today: "2026-12-16"))
        XCTAssertEqual(state.done, 1)
        XCTAssertEqual(state.remaining, 1)
        XCTAssertFalse(state.isComplete)
        XCTAssertFalse(state.doneToday)
        XCTAssertEqual(state.text, "1 von 2 diese Woche")
        XCTAssertEqual(state.daysLeft, 5)
        XCTAssertEqual(state.tightFrom, "2026-12-20")
        XCTAssertTrue(state.canCompleteToday)
        XCTAssertEqual(count(.perMonth, times: 1, done: [], today: "2026-12-16")?.text, "0 von 1 diesen Monat")
    }

    /// Knapp heißt: verbleibende Tage einschließlich heute <= offene Haken.
    func testTightWhenTheRemainingDaysRunOut() {
        // 2× pro Woche, nichts erledigt: ab Samstag knapp.
        XCTAssertEqual(count(times: 2, done: [], today: "2026-12-18")?.isTight, false)
        XCTAssertEqual(count(times: 2, done: [], today: "2026-12-19")?.isTight, true)
        XCTAssertEqual(count(times: 2, done: [], today: "2026-12-19")?.tightFrom, "2026-12-19")
        // Heute schon abgehakt: nicht in „Heute dran“, auch wenn es eng ist.
        XCTAssertEqual(count(times: 3, done: ["2026-12-19"], today: "2026-12-19")?.isTight, false)
        // Mehr offen als Tage übrig: trotzdem nur „heute dran“, nichts überfällig.
        XCTAssertEqual(count(times: 5, done: [], today: "2026-12-19")?.isTight, true)
        // Erreicht: erledigt bis zum nächsten Zeitraum.
        let full = count(times: 1, done: ["2026-12-14"], today: "2026-12-20")
        XCTAssertEqual(full?.isComplete, true)
        XCTAssertEqual(full?.isTight, false)
        XCTAssertEqual(full?.canCompleteToday, false)
        // Monat: am letzten Tag knapp, wenn noch einer fehlt.
        XCTAssertEqual(count(.perMonth, times: 1, done: [], today: "2026-12-30")?.isTight, false)
        XCTAssertEqual(count(.perMonth, times: 1, done: [], today: "2026-12-31")?.isTight, true)
        // Neue Woche: alles wieder offen, nichts wandert mit.
        XCTAssertEqual(count(times: 2, done: ["2026-12-19", "2026-12-20"], today: "2026-12-21")?.done, 0)
    }

    /// Weniger als schon erledigt: gilt als erreicht, der Text bleibt sinnvoll.
    func testLoweredTimesCountWhatIsDone() {
        let state = count(times: 1, done: ["2026-12-14", "2026-12-15"], today: "2026-12-16")
        XCTAssertEqual(state?.isComplete, true)
        XCTAssertEqual(state?.text, "1 von 1 diese Woche")
    }

    func testPlanStartsWithThePeriodAndTimesStayWithinLimits() {
        let task = TodoTask(listID: UUID(), title: "Saugen")
        task.updateSchedule(recurrence: .perWeek, weekdays: WeekdayMask.of([6]), intervalDays: 3, times: 2, points: 2,
                            reminderMinutes: 600, today: "2026-12-16")
        XCTAssertEqual(task.recurrence, .perWeek)
        XCTAssertEqual(task.nextDue, "2026-12-14")
        XCTAssertEqual(task.times, 2)
        XCTAssertNil(task.weekday)
        XCTAssertEqual(task.weekdays, 0)

        // Andere Anzahl: kein neuer Plan, Fälligkeit bleibt.
        task.updateSchedule(recurrence: .perWeek, weekdays: 0, intervalDays: 1, times: 9, points: 2,
                            reminderMinutes: 600, today: "2026-12-17")
        XCTAssertEqual(task.times, 7, "höchstens einmal am Tag")
        XCTAssertEqual(task.nextDue, "2026-12-14")

        task.updateSchedule(recurrence: .perMonth, weekdays: 0, intervalDays: 1, times: 40, points: 2,
                            reminderMinutes: nil, today: "2026-12-17")
        XCTAssertEqual(task.nextDue, "2026-12-01")
        XCTAssertEqual(task.times, 28)

        task.updateSchedule(recurrence: .weekly, weekdays: WeekdayMask.of([6]), intervalDays: 1, points: 2,
                            reminderMinutes: nil, today: "2026-12-17")
        XCTAssertEqual(task.timesPerPeriod, 0)
        XCTAssertEqual(task.times, 0)
        XCTAssertEqual(task.nextDue, "2026-12-19")
    }

    func testTexts() {
        XCTAssertEqual(ChoreFormat.schedule(recurrence: .perWeek, weekdays: 0, intervalDays: 1, times: 2), "2× pro Woche")
        XCTAssertEqual(ChoreFormat.schedule(recurrence: .perMonth, weekdays: 0, intervalDays: 1, times: 1), "1× pro Monat")
        XCTAssertEqual(ChoreFormat.schedule(recurrence: .perWeek, weekdays: 0, intervalDays: 1, times: 3, wide: true),
                       "3-mal pro Woche")
        let task = TodoTask(listID: UUID(), title: "Handtücher")
        task.updateSchedule(recurrence: .perWeek, weekdays: 0, intervalDays: 1, times: 1, points: 1, reminderMinutes: nil,
                            today: "2026-12-16")
        XCTAssertEqual(ChoreFormat.schedule(of: task), "1× pro Woche")
        XCTAssertEqual(TodoRecurrence(rawValue: "per_week"), .perWeek)
        XCTAssertEqual(TodoRecurrence(rawValue: "per_month"), .perMonth)
    }

    func testUploadValidation() {
        var row: SyncRow = [
            "recurrence": .string("per_week"), "interval_days": .int(1), "weekday": .null, "weekdays": .null,
            "times_per_period": .int(2), "points": .int(2), "next_due": .string("2026-12-14"), "reminder_minutes": .null,
        ]
        XCTAssertTrue(TodoRecurrenceRules.isValidTaskRow(row))
        row["times_per_period"] = .int(8)
        XCTAssertFalse(TodoRecurrenceRules.isValidTaskRow(row))
        row["recurrence"] = .string("per_month")
        XCTAssertTrue(TodoRecurrenceRules.isValidTaskRow(row))
        row["times_per_period"] = .int(29)
        XCTAssertFalse(TodoRecurrenceRules.isValidTaskRow(row))
        row["times_per_period"] = .int(2); row["weekday"] = .int(3)
        XCTAssertFalse(TodoRecurrenceRules.isValidTaskRow(row), "kein Wochentag bei einer Anzahl")
        // Server ohne die Spalte: Eine solche Aufgabe bleibt auf dem Gerät.
        row["weekday"] = .null
        row["times_per_period"] = nil
        XCTAssertFalse(TodoRecurrenceRules.isValidTaskRow(row))
        // Andere Arten ohne Anzahl.
        let weekly: SyncRow = [
            "recurrence": .string("weekly"), "interval_days": .int(1), "weekday": .int(6), "weekdays": .int(32),
            "times_per_period": .int(2), "points": .int(2), "next_due": .string("2026-12-19"), "reminder_minutes": .null,
        ]
        XCTAssertFalse(TodoRecurrenceRules.isValidTaskRow(weekly))
    }

    // MARK: Liste, Zeile, Erinnerungen, Uhr

    private func makeList() -> TodoList {
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        return list
    }

    private func task(_ title: String, _ recurrence: TodoRecurrence, times: Int, in list: TodoList,
                      reminder: Int? = nil) -> TodoTask {
        let task = TodoTask(listID: list.id, title: title)
        task.updateSchedule(recurrence: recurrence, weekdays: 0, intervalDays: 1, times: times, points: 2,
                            reminderMinutes: reminder, today: "2026-12-14")
        return task
    }

    private func completion(_ task: TodoTask, on day: String, by user: UUID? = nil) -> TaskCompletion {
        let done = TaskCompletion(householdID: UUID(), listID: task.listID, taskID: task.id)
        done.dueOn = day
        done.doneOn = day
        done.userID = user
        done.points = task.points
        return done
    }

    func testGroupsAndOpenCount() {
        let list = makeList()
        let vacuum = task("Saugen", .perWeek, times: 2, in: list)
        let towels = task("Handtücher", .perWeek, times: 1, in: list)
        let plants = task("Pflanzen", .perWeek, times: 5, in: list)
        let fridge = task("Kühlschrank", .perMonth, times: 1, in: list)
        let bath = TodoTask(listID: list.id, title: "Bad")
        bath.updateSchedule(recurrence: .weekly, weekdays: WeekdayMask.of([6]), intervalDays: 1, points: 3,
                            reminderMinutes: nil, today: "2026-12-14")
        let bulb = TodoTask(listID: list.id, title: "Glühbirne")
        let done = [completion(towels, on: "2026-12-15")]
        // Mittwoch: Pflanzen (5 offen, 5 Tage) sind knapp.
        let groups = ChoreDayGroups([towels, vacuum, plants, fridge, bath, bulb], in: list, completions: done,
                                    today: "2026-12-16")
        XCTAssertEqual(groups.due.map(\.title), ["Pflanzen"])
        XCTAssertEqual(groups.thisWeek.map(\.title), ["Saugen", "Handtücher"], "erreichte zuletzt")
        XCTAssertEqual(groups.thisMonth.map(\.title), ["Kühlschrank"])
        XCTAssertEqual(groups.later.map(\.title), ["Bad"])
        XCTAssertEqual(groups.other.map(\.title), ["Glühbirne"])
        XCTAssertEqual(groups.openCount, 2)
        XCTAssertTrue(groups.isSplit)

        // Sonntag: Saugen (2 offen, 1 Tag) ist knapp; Handtücher bleiben erledigt.
        let sunday = ChoreDayGroups([towels, vacuum], in: list, completions: done, today: "2026-12-20")
        XCTAssertEqual(sunday.due.map(\.title), ["Saugen"])
        XCTAssertEqual(sunday.thisWeek.map(\.title), ["Handtücher"])
        // Heute schon abgehakt: nicht in „Heute dran“, sondern bei „Erledigt heute“.
        let today = ChoreDayGroups([vacuum], in: list, completions: [completion(vacuum, on: "2026-12-20")],
                                   today: "2026-12-20")
        XCTAssertTrue(today.due.isEmpty)
        XCTAssertTrue(today.thisWeek.isEmpty)
        XCTAssertEqual(today.doneToday.map(\.title), ["Saugen"])
    }

    func testRowStateShowsProgressAndNeverOverdue() throws {
        let list = makeList()
        let vacuum = task("Saugen", .perWeek, times: 2, in: list)
        let me = UUID()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let friday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 10)))
        let first = completion(vacuum, on: "2026-12-15", by: me)
        first.createdAt = friday.addingTimeInterval(-3 * 86400)
        let open = ChoreRowState.make(for: vacuum, completions: [first], me: me, isWorking: false, now: friday, calendar: calendar)
        XCTAssertFalse(open.isDoneForCurrentDue)
        XCTAssertFalse(open.isOverdue, "nextDue liegt in der Vergangenheit, trotzdem nicht rot")
        XCTAssertEqual(open.count?.text, "1 von 2 diese Woche")

        let second = completion(vacuum, on: "2026-12-18", by: me)
        second.createdAt = friday
        let full = ChoreRowState.make(for: vacuum, completions: [first, second], me: me, isWorking: false, now: friday,
                                      calendar: calendar)
        XCTAssertTrue(full.isDoneForCurrentDue)
        XCTAssertTrue(full.canUndoLast)
    }

    func testRemindersOnlyWhenItGetsTight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        // Mittwoch, 16. Dezember, 10 Uhr.
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 10)))
        let list = makeList()
        let vacuum = task("Saugen", .perWeek, times: 2, in: list, reminder: 18 * 60)
        let towels = task("Handtücher", .perWeek, times: 1, in: list, reminder: 18 * 60)
        let fridge = task("Kühlschrank", .perMonth, times: 1, in: list, reminder: 18 * 60)
        let done = [completion(towels, on: "2026-12-14")]

        let planned = ChoreReminders.plan(tasks: [vacuum, towels, fridge], lists: [list], completions: done,
                                          now: now, calendar: calendar)
        // Saugen: knapp ab Samstag (2 offen, 2 Tage). Handtücher erledigt, nächste
        // Woche erst am Sonntag knapp (außerhalb des Blicks). Kühlschrank erst am 31.
        XCTAssertEqual(planned.map(\.day), ["2026-12-19", "2026-12-20"])
        XCTAssertEqual(planned.first?.body, "Saugen: noch 2-mal diese Woche (2 Punkte)")
        // Für den Sonntag gilt der Stand von jetzt; nach dem nächsten Abgleich wird neu geplant.
        XCTAssertEqual(planned.last?.body, "Saugen: noch 2-mal diese Woche (2 Punkte)")
        XCTAssertEqual(planned.first?.date, calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 18)))

        // Samstag erledigt: nur noch Sonntag, falls noch einer fehlt.
        let saturday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 19)))
        let after = ChoreReminders.plan(tasks: [vacuum], lists: [list], completions: [completion(vacuum, on: "2026-12-19")],
                                        now: saturday, calendar: calendar)
        XCTAssertEqual(after.map(\.day), ["2026-12-20"])
        XCTAssertEqual(after.first?.body, "Saugen: noch einmal diese Woche (2 Punkte)")
        // Ohne Uhrzeit keine Erinnerung.
        vacuum.reminderMinutes = nil
        XCTAssertTrue(ChoreReminders.plan(tasks: [vacuum], lists: [list], completions: [], now: saturday, calendar: calendar).isEmpty)
    }

    func testWatchItemsFollowTheApp() throws {
        let list = makeList()
        let vacuum = task("Saugen", .perWeek, times: 2, in: list)
        let towels = task("Handtücher", .perWeek, times: 1, in: list)
        let fridge = task("Kühlschrank", .perMonth, times: 1, in: list)
        let done = [completion(towels, on: "2026-12-15"), completion(vacuum, on: "2026-12-16")]
        let items = WatchListIntake.choreItems([vacuum, towels, fridge], completions: done, today: "2026-12-16")
        let byTitle = Dictionary(uniqueKeysWithValues: items.map { ($0.title, $0) })

        let saugen = try XCTUnwrap(byTitle["Saugen"])
        XCTAssertEqual(saugen.progress, "1 von 2 diese Woche")
        XCTAssertEqual(saugen.period, "week")
        XCTAssertFalse(saugen.isDone)
        XCTAssertEqual(saugen.earliest, "2026-12-17", "heute schon abgehakt")
        XCTAssertEqual(saugen.nextDue, "2026-12-20", "knapp erst am Sonntag")

        let handtuecher = try XCTUnwrap(byTitle["Handtücher"])
        XCTAssertTrue(handtuecher.isDone)
        XCTAssertEqual(handtuecher.nextDue, "2026-12-21")

        let kuehlschrank = try XCTUnwrap(byTitle["Kühlschrank"])
        XCTAssertEqual(kuehlschrank.period, "month")
        XCTAssertEqual(kuehlschrank.earliest, "2026-12-16")
        XCTAssertEqual(kuehlschrank.nextDue, "2026-12-31")

        // Knapp: nextDue ist heute, so zählt auch eine ältere Uhr „Heute dran“.
        let sunday = WatchListIntake.choreItems([vacuum], completions: [], today: "2026-12-20")
        XCTAssertEqual(sunday.first?.nextDue, "2026-12-20")
        XCTAssertEqual(sunday.first?.progress, "0 von 2 diese Woche")

        // Eine ältere Uhr ohne die neuen Felder liest den Stand trotzdem.
        let data = try JSONEncoder().encode(saugen)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        legacy["progress"] = nil
        legacy["period"] = nil
        let decoded = try JSONDecoder().decode(WatchChoreItem.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertNil(decoded.progress)
        XCTAssertEqual(decoded.nextDue, saugen.nextDue)
    }
}

// MARK: - Abgleich, Abhaken, ältere App-Stände

@MainActor
final class TimesPerPeriodSyncTests: XCTestCase {
    private let anna = UUID()
    private let household = UUID()
    private let today = PlainDay.string(from: .now)

    private func state(of device: Device) -> SyncState {
        device.engine.store.load()
    }

    private func serverRow(_ server: FakeSyncBackend, _ task: TodoTask) throws -> SyncRow {
        try XCTUnwrap(server.tables[.todoTasks]?[SyncFormat.key(task.id)])
    }

    /// Server mit mehreren Wochentagen, aber ohne Anzahl; zwei Geräte desselben Kontos.
    private func twoDevicesBeforeTheMigration() async throws -> (FakeSyncBackend, Device, Device, TodoTask) {
        let server = FakeSyncBackend()
        server.supportsTimes = false
        let a = try Device(backend: server, user: anna)
        let b = try Device(backend: server, user: anna)
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        a.context.insert(list)
        let task = TodoTask(listID: list.id, title: "Saugen")
        task.updateSchedule(recurrence: .weekly, weekdays: WeekdayMask.of([6]), intervalDays: 1, points: 2,
                            reminderMinutes: nil, today: today)
        a.context.insert(task)
        try a.context.save()
        try await a.sync()
        try await b.sync()
        return (server, a, b, task)
    }

    func testWithoutServerSupportNothingChanges() async throws {
        let (server, a, _, task) = try await twoDevicesBeforeTheMigration()
        XCTAssertEqual(state(of: a).format, 2)
        XCTAssertFalse(state(of: a).includesTimes)
        XCTAssertNil(try serverRow(server, task)["times_per_period"], "Die Spalte geht nicht an einen Server ohne sie")
        // Eine Aufgabe mit Anzahl (nur denkbar, wenn sie trotzdem entsteht) bleibt auf dem Gerät.
        task.updateSchedule(recurrence: .perWeek, weekdays: 0, intervalDays: 1, times: 2, points: 2, reminderMinutes: nil,
                            today: today)
        try a.context.save()
        let report = try await a.sync()
        XCTAssertEqual(report.uploaded, 0)
        XCTAssertEqual(try serverRow(server, task).string("recurrence"), "weekly")
    }

    /// Nach dem Update der App und der Migration: Nichts geht fälschlich hoch,
    /// die Anzahl vom anderen Gerät kommt an.
    func testUpgradeUploadsNothingAndTakesTheServersCount() async throws {
        let (server, a, b, task) = try await twoDevicesBeforeTheMigration()
        server.supportsTimes = true

        let first = try await b.sync()
        XCTAssertEqual(first.uploaded, 0, "Beim Umstieg darf nichts hochgehen")
        XCTAssertTrue(state(of: b).includesTimes)
        let mine = try XCTUnwrap(b.tasks().first)
        mine.updateSchedule(recurrence: .perWeek, weekdays: 0, intervalDays: 1, times: 2, points: 2, reminderMinutes: 540,
                            today: today)
        try b.context.save()
        let upload = try await b.sync()
        XCTAssertEqual(upload.uploaded, 1)
        let row = try serverRow(server, task)
        XCTAssertEqual(row.string("recurrence"), "per_week")
        XCTAssertEqual(row.int("times_per_period"), 2)
        XCTAssertEqual(row["weekday"], .null)
        XCTAssertEqual(row["weekdays"], .null)
        XCTAssertEqual(row.string("next_due"), ChorePeriod.start(of: today, recurrence: .perWeek))

        let report = try await a.sync()
        XCTAssertEqual(report.uploaded, 0)
        let copy = try XCTUnwrap(a.tasks().first)
        XCTAssertEqual(copy.recurrence, .perWeek)
        XCTAssertEqual(copy.times, 2)
        XCTAssertEqual(ChoreFormat.schedule(of: copy), "2× pro Woche")
        let quiet = try await a.sync()
        XCTAssertEqual(quiet, SyncReport())

        // Zurück auf Wochentag: Die Anzahl geht leer hoch.
        copy.updateSchedule(recurrence: .weekly, weekdays: WeekdayMask.of([6]), intervalDays: 1, points: 2,
                            reminderMinutes: nil, today: today)
        try a.context.save()
        try await a.sync()
        XCTAssertEqual(try serverRow(server, task)["times_per_period"], .null)
        XCTAssertEqual(try serverRow(server, task).string("recurrence"), "weekly")
    }

    /// Vor dem Umstieg hier geändert (nur der Titel): Die Änderung geht hoch,
    /// die Anzahl der anderen bleibt.
    func testPendingEditFromBeforeTheUpgradeKeepsTheCount() async throws {
        let (server, a, b, task) = try await twoDevicesBeforeTheMigration()
        try XCTUnwrap(a.tasks().first).update(title: "Staubsaugen")
        try a.context.save()

        server.supportsTimes = true
        try await b.sync()
        try XCTUnwrap(b.tasks().first)
            .updateSchedule(recurrence: .perWeek, weekdays: 0, intervalDays: 1, times: 3, points: 2, reminderMinutes: nil,
                            today: today)
        try b.context.save()
        try await b.sync()

        // A kannte die Anzahl beim Ändern nicht: Wie auf dem Server bleibt der Plan.
        let report = try await a.sync()
        XCTAssertEqual(report.uploaded, 1)
        let row = try serverRow(server, task)
        XCTAssertEqual(row.string("title"), "Staubsaugen")
        XCTAssertEqual(row.string("recurrence"), "per_week")
        XCTAssertEqual(row.int("times_per_period"), 3)
        XCTAssertEqual(try a.tasks().first?.times, 3)
        XCTAssertTrue(state(of: a).pendingTimesMerge.isEmpty)
        try await b.sync()
        XCTAssertEqual(try b.tasks().first?.title, "Staubsaugen")
    }

    /// Eine App, die die Anzahl nicht kennt, speichert die Aufgabe als einmalige
    /// (ohne `times_per_period`): Der Server behält den Plan, der Titel gilt.
    func testOldAppCannotDestroyThePlan() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: anna)
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        device.context.insert(list)
        let task = TodoTask(listID: list.id, title: "Saugen")
        task.updateSchedule(recurrence: .perWeek, weekdays: 0, intervalDays: 1, times: 2, points: 2, reminderMinutes: 600,
                            today: today)
        device.context.insert(task)
        try device.context.save()
        try await device.sync()

        var row = try serverRow(server, task).filter {
            !["times_per_period", "change_seq", "updated_at", "deleted_at"].contains($0.key)
        }
        row["title"] = .string("Staubsaugen")
        row["recurrence"] = .string("none")
        row["next_due"] = .null
        row["reminder_minutes"] = .null
        row["is_completed"] = .bool(true)
        try await server.backend(for: anna).upsert([row], into: .todoTasks)

        let stored = try serverRow(server, task)
        XCTAssertEqual(stored.string("recurrence"), "per_week")
        XCTAssertEqual(stored.int("times_per_period"), 2)
        XCTAssertEqual(stored.int("reminder_minutes"), 600)
        XCTAssertEqual(stored.bool("is_completed"), false)
        let report = try await device.sync()
        XCTAssertEqual(report.uploaded, 0)
        XCTAssertEqual(task.title, "Staubsaugen")
        XCTAssertEqual(task.recurrence, .perWeek)
        XCTAssertEqual(task.times, 2)
    }

    /// Ältere App: unbekannte Art heißt „einmalig“, nichts stürzt ab, die Zeile
    /// wird nicht als Aufgabe mit Punkten behandelt.
    func testUnknownKindReadsAsOneOff() {
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        let task = TodoTask(listID: list.id, title: "Zukunft")
        task.recurrenceRawValue = "per_year"
        task.nextDue = today
        XCTAssertEqual(task.recurrence, .none)
        XCTAssertFalse(task.isChore(in: list))
        XCTAssertNil(task.count(completions: [], today: today))
    }

    // MARK: Abhaken

    private func sharedTask(_ server: FakeSyncBackend, on device: Device, times: Int) async throws -> TodoTask {
        server.addMember(anna, to: household)
        try await device.sync()
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        let task = TodoTask(listID: list.id, title: "Saugen")
        task.updateSchedule(recurrence: .perWeek, weekdays: 0, intervalDays: 1, times: times, points: 2,
                            reminderMinutes: nil, today: today)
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
        try await device.sync()
        return try XCTUnwrap(device.tasks().first)
    }

    func testCompletingCountsPerDayUntilTheTimesAreReached() async throws {
        let server = FakeSyncBackend()
        let a = try Device(backend: server, user: anna)
        let mine = try await sharedTask(server, on: a, times: 1)
        XCTAssertEqual(mine.times, 1)

        let backend = FakeChoreBackend(server: server, user: anna, today: today)
        let actions = ChoreActions(backend: backend, isSignedIn: { true }) {}
        let done = await actions.complete(mine, in: a.context)
        XCTAssertTrue(done)
        let completion = try XCTUnwrap(try a.context.fetch(FetchDescriptor<TaskCompletion>()).first)
        XCTAssertEqual(completion.dueOn, today)
        XCTAssertEqual(completion.points, 2)
        try await a.sync()
        XCTAssertEqual(mine.nextDue, ChorePeriod.start(of: today, recurrence: .perWeek), "Abhaken ändert den Plan nicht")

        // Erreicht: Die App sagt es, ohne den Server zu fragen.
        let calls = backend.calls
        let again = await actions.complete(mine, in: a.context)
        XCTAssertFalse(again)
        XCTAssertEqual(backend.calls, calls)
        XCTAssertEqual(actions.errorMessage, "Für diese Woche ist schon alles abgehakt.")

        // Mehr Haken erlaubt: heute trotzdem nicht noch einmal.
        mine.updateSchedule(recurrence: .perWeek, weekdays: 0, intervalDays: 1, times: 3, points: 2, reminderMinutes: nil,
                            today: today)
        let today2 = await actions.complete(mine, in: a.context)
        XCTAssertFalse(today2)
        XCTAssertEqual(backend.calls, calls)
        XCTAssertEqual(actions.errorMessage, "Heute ist schon abgehakt. Das nächste Mal geht ab morgen.")
    }

    /// Hat jemand anderes inzwischen den letzten Haken gesetzt, lehnt der Server ab.
    func testServerDecidesTheLastOpenTick() async throws {
        let server = FakeSyncBackend()
        let a = try Device(backend: server, user: anna)
        let mine = try await sharedTask(server, on: a, times: 1)
        let sophie = UUID()
        server.addMember(sophie, to: household)
        let other = FakeChoreBackend(server: server, user: sophie, today: today)
        let start = try XCTUnwrap(ChorePeriod.start(of: today, recurrence: .perWeek))
        _ = try await other.complete(id: UUID(), task: mine.id, expectedDue: start, doneOn: today)

        let actions = ChoreActions(backend: FakeChoreBackend(server: server, user: anna, today: today), isSignedIn: { true }) {}
        let done = await actions.complete(mine, in: a.context)
        XCTAssertFalse(done)
        XCTAssertEqual(actions.errorMessage, "Das ist für diese Runde schon erledigt.")
    }
}

// MARK: - Schema V7 nach V8

@MainActor
final class TimesPerPeriodSchemaTests: XCTestCase {
    func testV7StoreMigratesToV8WithoutCount() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("v8-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("v7.store")

        let schema = Schema(versionedSchema: AppSchemaV7.self)
        do {
            let container = try ModelContainer(
                for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)]
            )
            let context = ModelContext(container)
            let list = TodoList(name: "Haushalt")
            list.countsPoints = true
            context.insert(list)
            let laundry = AppSchemaV7.TodoTask(listID: list.id, title: "Wäsche")
            laundry.recurrenceRawValue = "weekly"
            laundry.weekday = 1
            laundry.weekdaysMask = 41
            laundry.points = 3
            laundry.nextDue = "2026-12-17"
            laundry.reminderMinutes = 540
            context.insert(laundry)
            context.insert(AppSchemaV7.TodoTask(listID: list.id, title: "Einmalig"))
            try context.save()
        }

        let container = try AppModelContainer.make(storeURL: url, inMemory: false)
        let context = ModelContext(container)
        let tasks = try context.fetch(FetchDescriptor<TodoTask>())
        XCTAssertEqual(tasks.count, 2)
        XCTAssertTrue(tasks.allSatisfy { $0.timesPerPeriod == 0 && $0.times == 0 })
        let laundry = try XCTUnwrap(tasks.first { $0.title == "Wäsche" })
        XCTAssertEqual(laundry.weekdays, 41)
        XCTAssertEqual(laundry.nextDue, "2026-12-17")

        // Zeile wie vor dem Update: ohne die neue Spalte unverändert (Fingerabdruck bleibt).
        let row = try XCTUnwrap(SyncLocalStore.rows(of: .todoTasks, in: context, format: 2)[SyncFormat.key(laundry.id)])
        XCTAssertNil(row["times_per_period"])
        XCTAssertEqual(row.int("weekdays"), 41)

        laundry.updateSchedule(recurrence: .perMonth, weekdays: 0, intervalDays: 1, times: 2, points: 3,
                               reminderMinutes: 540, today: "2026-12-16")
        try context.save()
        let again = ModelContext(try AppModelContainer.make(storeURL: url, inMemory: false))
        let reloaded = try XCTUnwrap(try again.fetch(FetchDescriptor<TodoTask>()).first { $0.title == "Wäsche" })
        XCTAssertEqual(reloaded.timesPerPeriod, 2)
        XCTAssertEqual(reloaded.recurrence, .perMonth)
        XCTAssertEqual(reloaded.nextDue, "2026-12-01")
    }
}
#endif
