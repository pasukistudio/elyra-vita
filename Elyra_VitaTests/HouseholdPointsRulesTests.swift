@testable import Elyra_Vita
import Foundation
import SwiftData
import XCTest

/// Regeln der wiederkehrenden Aufgaben, wie die Datenbank sie prüft.
@MainActor
final class HouseholdPointsRulesTests: XCTestCase {
    // 2026-12-14 ist ein Montag, 2026-12-19 ein Samstag.

    func testPlainDayRoundTripAndWeekday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Pacific/Auckland")!
        let date = PlainDay.date(from: "2026-12-19", calendar: calendar)!
        XCTAssertEqual(PlainDay.string(from: date, calendar: calendar), "2026-12-19")
        XCTAssertEqual(PlainDay.isoWeekday(of: "2026-12-14"), 1)
        XCTAssertEqual(PlainDay.isoWeekday(of: "2026-12-20"), 7)
        XCTAssertEqual(PlainDay.adding(18, to: "2026-12-14"), "2027-01-01")
        XCTAssertEqual(PlainDay.adding(1, to: "2028-02-28"), "2028-02-29")
        XCTAssertTrue(PlainDay.isValid("2026-12-14"))
        XCTAssertFalse(PlainDay.isValid("2026-02-30"))
        XCTAssertFalse(PlainDay.isValid("14.12.2026"))
    }

    func testFirstDueIsNextMatchingWeekdayOrToday() {
        XCTAssertEqual(TodoRecurrenceRules.firstDue(recurrence: .weekly, weekday: 6, today: "2026-12-14"), "2026-12-19")
        XCTAssertEqual(TodoRecurrenceRules.firstDue(recurrence: .weekly, weekday: 1, today: "2026-12-14"), "2026-12-14")
        XCTAssertEqual(TodoRecurrenceRules.firstDue(recurrence: .weekly, weekday: 7, today: "2026-12-19"), "2026-12-20")
        XCTAssertEqual(TodoRecurrenceRules.firstDue(recurrence: .interval, weekday: nil, today: "2026-12-14"), "2026-12-14")
        XCTAssertNil(TodoRecurrenceRules.firstDue(recurrence: .none, weekday: nil, today: "2026-12-14"))
    }

    /// Wie `complete_task`: einen Tag früher, außer bei Abständen unter drei Tagen.
    func testCompletingEarlyFollowsTheServerRule() {
        XCTAssertTrue(TodoRecurrenceRules.canComplete(recurrence: .weekly, intervalDays: 1, weekdays: WeekdayMask.bit(6), nextDue: "2026-12-19", today: "2026-12-18"))
        XCTAssertFalse(TodoRecurrenceRules.canComplete(recurrence: .weekly, intervalDays: 1, weekdays: WeekdayMask.bit(6), nextDue: "2026-12-19", today: "2026-12-17"))
        XCTAssertFalse(TodoRecurrenceRules.canComplete(recurrence: .interval, intervalDays: 2, weekdays: 0, nextDue: "2026-12-19", today: "2026-12-18"))
        XCTAssertTrue(TodoRecurrenceRules.canComplete(recurrence: .interval, intervalDays: 3, weekdays: 0, nextDue: "2026-12-19", today: "2026-12-18"))
        XCTAssertTrue(TodoRecurrenceRules.canComplete(recurrence: .interval, intervalDays: 1, weekdays: 0, nextDue: "2026-12-10", today: "2026-12-14"))
        XCTAssertFalse(TodoRecurrenceRules.canComplete(recurrence: .none, intervalDays: 1, weekdays: 0, nextDue: "2026-12-10", today: "2026-12-14"))
        XCTAssertTrue(TodoRecurrenceRules.isOverdue(nextDue: "2026-12-13", today: "2026-12-14"))
        XCTAssertFalse(TodoRecurrenceRules.isOverdue(nextDue: "2026-12-14", today: "2026-12-14"))
    }

    func testFollowingDueMatchesTheServer() {
        // Wochentag: der nächste Samstag nach dem Erledigen (oder der Fälligkeit, wenn früher erledigt).
        XCTAssertEqual(TodoRecurrenceRules.following(recurrence: .weekly, intervalDays: 1, weekdays: WeekdayMask.bit(6),
                                                     nextDue: "2026-12-19", doneOn: "2026-12-19"), "2026-12-26")
        XCTAssertEqual(TodoRecurrenceRules.following(recurrence: .weekly, intervalDays: 1, weekdays: WeekdayMask.bit(6),
                                                     nextDue: "2026-12-19", doneOn: "2026-12-18"), "2026-12-26")
        XCTAssertEqual(TodoRecurrenceRules.following(recurrence: .weekly, intervalDays: 1, weekdays: WeekdayMask.bit(6),
                                                     nextDue: "2026-12-12", doneOn: "2026-12-14"), "2026-12-19")
        XCTAssertEqual(TodoRecurrenceRules.following(recurrence: .interval, intervalDays: 2, weekdays: 0,
                                                     nextDue: "2026-12-10", doneOn: "2026-12-14"), "2026-12-16")
    }

    func testOnlyOwnTicksWithin48HoursCanBeUndone() {
        let me = UUID()
        let now = Date()
        XCTAssertTrue(TodoRecurrenceRules.canUndo(userID: me, createdAt: now.addingTimeInterval(-47 * 3600), me: me, now: now))
        XCTAssertFalse(TodoRecurrenceRules.canUndo(userID: me, createdAt: now.addingTimeInterval(-49 * 3600), me: me, now: now))
        XCTAssertFalse(TodoRecurrenceRules.canUndo(userID: UUID(), createdAt: now, me: me, now: now))
        XCTAssertFalse(TodoRecurrenceRules.canUndo(userID: nil, createdAt: now, me: me, now: now))
        XCTAssertFalse(TodoRecurrenceRules.canUndo(userID: me, createdAt: now, me: nil, now: now))
    }

    func testScheduleChangeResetsDueButOtherEditsKeepTheServersDue() {
        let task = TodoTask(listID: UUID(), title: "Wäsche", dueDate: .now)
        task.update(isCompleted: true)
        task.updateSchedule(recurrence: .weekly, weekday: 6, intervalDays: 1, points: 3, reminderMinutes: 540, today: "2026-12-14")
        XCTAssertEqual(task.nextDue, "2026-12-19")
        XCTAssertFalse(task.isCompleted)
        XCTAssertNil(task.dueDate)

        // Der Server hat inzwischen vorgerückt; Punkte ändern lässt die Fälligkeit.
        task.nextDue = "2026-12-26"
        task.updateSchedule(recurrence: .weekly, weekday: 6, intervalDays: 1, points: 5, reminderMinutes: nil, today: "2026-12-20")
        XCTAssertEqual(task.nextDue, "2026-12-26")
        XCTAssertEqual(task.points, 5)
        XCTAssertNil(task.reminderMinutes)

        // Neuer Wochentag: neu ab heute.
        task.updateSchedule(recurrence: .weekly, weekday: 7, intervalDays: 1, points: 5, reminderMinutes: nil, today: "2026-12-20")
        XCTAssertEqual(task.nextDue, "2026-12-20")

        // Werte außerhalb der Grenzen der Datenbank werden begrenzt.
        task.updateSchedule(recurrence: .interval, weekday: nil, intervalDays: 999, points: 0, reminderMinutes: 5000, today: "2026-12-20")
        XCTAssertEqual(task.intervalDays, 365)
        XCTAssertEqual(task.points, 1)
        XCTAssertEqual(task.reminderMinutes, 1439)
        XCTAssertNil(task.weekday)

        task.updateSchedule(recurrence: .none, weekday: nil, intervalDays: 1, points: 1, reminderMinutes: nil, today: "2026-12-20")
        XCTAssertNil(task.nextDue)
        XCTAssertFalse(task.isRecurring)
    }

    func testUploadValidationMatchesTheDatabaseChecks() {
        let valid: SyncRow = [
            "recurrence": .string("weekly"), "interval_days": .int(1), "weekday": .int(6), "points": .int(3),
            "next_due": .string("2026-12-19"), "reminder_minutes": .int(540),
        ]
        XCTAssertTrue(TodoRecurrenceRules.isValidTaskRow(valid))
        XCTAssertTrue(TodoRecurrenceRules.isValidTaskRow([:]), "Ohne die Spalten (alter Server) gilt die Zeile")
        var row = valid
        row["weekday"] = .null
        XCTAssertFalse(TodoRecurrenceRules.isValidTaskRow(row))
        row = valid; row["next_due"] = .null
        XCTAssertFalse(TodoRecurrenceRules.isValidTaskRow(row))
        row = valid; row["points"] = .int(6)
        XCTAssertFalse(TodoRecurrenceRules.isValidTaskRow(row))
        row = valid; row["interval_days"] = .int(0)
        XCTAssertFalse(TodoRecurrenceRules.isValidTaskRow(row))
        row = valid; row["reminder_minutes"] = .int(1440)
        XCTAssertFalse(TodoRecurrenceRules.isValidTaskRow(row))
        row = valid; row["recurrence"] = .string("monthly")
        XCTAssertFalse(TodoRecurrenceRules.isValidTaskRow(row))
        row = valid; row["weekday"] = .int(8)
        XCTAssertFalse(TodoRecurrenceRules.isValidTaskRow(row))
        row = valid; row["recurrence"] = .string("none"); row["next_due"] = .null; row["weekday"] = .null
        XCTAssertTrue(TodoRecurrenceRules.isValidTaskRow(row))
    }

    func testServerMessagesAreGerman() {
        XCTAssertEqual(ChoreMessages.text(forServerMessage: "already done"), "Das ist für diese Runde schon erledigt.")
        XCTAssertEqual(ChoreMessages.text(forServerMessage: "too late to undo"),
                       "Nach 48 Stunden lässt sich ein Haken nicht mehr zurücknehmen.")
        XCTAssertEqual(ChoreMessages.text(forServerMessage: "not due yet"), "Das ist noch nicht fällig.")
        XCTAssertEqual(ChoreMessages.text(for: URLError(.notConnectedToInternet)),
                       "Keine Verbindung. Zum Abhaken mit Punkten brauchst du Internet.")
        XCTAssertTrue(ChoreMessages.text(forServerMessage: "boom").hasPrefix("Das hat nicht geklappt"))
    }

    func testTextsNameScheduleAndPoints() {
        XCTAssertEqual(ChoreFormat.schedule(recurrence: .weekly, weekday: 6, intervalDays: 1), "Jeden Samstag")
        XCTAssertEqual(ChoreFormat.schedule(recurrence: .interval, weekday: nil, intervalDays: 1), "Jeden Tag")
        XCTAssertEqual(ChoreFormat.schedule(recurrence: .interval, weekday: nil, intervalDays: 3), "Alle 3 Tage")
        XCTAssertEqual(ChoreFormat.points(1), "1 Punkt")
        XCTAssertEqual(ChoreFormat.points(4), "4 Punkte")
    }

    // MARK: Erinnerungen

    func testRemindersOnlyForOpenChoresInPointListsInTheFuture() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 10))!
        let points = TodoList(name: "Haushalt")
        points.countsPoints = true
        let plain = TodoList(name: "Privat")
        func task(_ title: String, list: TodoList, due: String, minutes: Int?) -> TodoTask {
            let task = TodoTask(listID: list.id, title: title)
            task.updateSchedule(recurrence: .interval, weekday: nil, intervalDays: 2, points: 2,
                                reminderMinutes: minutes, today: due)
            return task
        }
        let later = task("Müll", list: points, due: "2026-12-14", minutes: 18 * 60)
        let past = task("Früh", list: points, due: "2026-12-14", minutes: 8 * 60)
        let silent = task("Still", list: points, due: "2026-12-15", minutes: nil)
        let other = task("Privat", list: plain, due: "2026-12-15", minutes: 9 * 60)
        let done = task("Erledigt", list: points, due: "2026-12-15", minutes: 9 * 60)
        let completion = TaskCompletion(householdID: UUID(), listID: points.id, taskID: done.id)
        completion.dueOn = "2026-12-15"

        let planned = ChoreReminders.plan(
            tasks: [later, past, silent, other, done], lists: [points, plain], completions: [completion],
            now: now, calendar: calendar
        )
        XCTAssertEqual(planned.map(\.taskID), [later.id])
        XCTAssertEqual(planned.first?.date, calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 18)))
        XCTAssertEqual(planned.first?.body, "Müll ist fällig (2 Punkte)")
    }

    func testChoreRowStateShowsOverdueAndLastCompletion() {
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        let task = TodoTask(listID: list.id, title: "Handtücher")
        task.updateSchedule(recurrence: .interval, weekday: nil, intervalDays: 2, points: 1, reminderMinutes: nil,
                            today: PlainDay.adding(-1, to: PlainDay.string(from: .now))!)
        XCTAssertTrue(task.isChore(in: list))
        XCTAssertFalse(task.isChore(in: TodoList(name: "Ohne Punkte")))
        let other = UUID()
        let old = TaskCompletion(householdID: UUID(), listID: list.id, taskID: task.id)
        old.userID = other
        old.dueOn = "2026-01-01"
        old.createdAt = .now.addingTimeInterval(-3 * 86400)
        let state = ChoreRowState.make(for: task, completions: [old], me: UUID(), isWorking: false)
        XCTAssertTrue(state.isOverdue)
        XCTAssertFalse(state.isDoneForCurrentDue)
        XCTAssertFalse(state.canUndoLast)
        XCTAssertEqual(state.last?.id, old.id)
    }
}

// MARK: - Schema V4 nach V5

@MainActor
final class HouseholdPointsSchemaTests: XCTestCase {
    func testV4StoreMigratesToV5WithTasksUnchanged() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("v5-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("v4.store")

        let schema = Schema(versionedSchema: AppSchemaV4.self)
        var listID = UUID()
        do {
            let container = try ModelContainer(
                for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)]
            )
            let context = ModelContext(container)
            let list = AppSchemaV4.TodoList(name: "Haushalt")
            listID = list.id
            context.insert(list)
            let task = AppSchemaV4.TodoTask(listID: list.id, title: "Wäsche")
            task.note = "60 Grad"
            task.priority = 2
            task.isCompleted = true
            context.insert(task)
            context.insert(AppSchemaV4.TodoTask(listID: list.id, title: "Bad"))
            context.insert(AppSchemaV5.Habit(name: "Lesen"))
            context.insert(WaterEntry(amount: 250))
            try context.save()
        }

        let container = try AppModelContainer.make(storeURL: url, inMemory: false)
        let context = ModelContext(container)
        let lists = try context.fetch(FetchDescriptor<TodoList>())
        XCTAssertEqual(lists.map(\.id), [listID])
        XCTAssertEqual(lists.first?.countsPoints, false)
        let tasks = try context.fetch(FetchDescriptor<TodoTask>())
        XCTAssertEqual(Set(tasks.map(\.title)), ["Wäsche", "Bad"])
        for task in tasks {
            XCTAssertEqual(task.recurrence, .none)
            XCTAssertEqual(task.intervalDays, 1)
            XCTAssertNil(task.weekday)
            XCTAssertEqual(task.points, 1)
            XCTAssertNil(task.nextDue)
            XCTAssertNil(task.reminderMinutes)
        }
        let washing = try XCTUnwrap(tasks.first { $0.title == "Wäsche" })
        XCTAssertEqual(washing.note, "60 Grad")
        XCTAssertEqual(washing.priority, 2)
        XCTAssertTrue(washing.isCompleted)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Habit>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WaterEntry>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TaskCompletion>()), 0)

        // Neue Felder und Erledigungen speichern und wieder lesen.
        washing.updateSchedule(recurrence: .weekly, weekday: 6, intervalDays: 1, points: 3, reminderMinutes: 540, today: "2026-12-14")
        context.insert(TaskCompletion(householdID: UUID(), listID: listID, taskID: washing.id))
        try context.save()
        let again = ModelContext(try AppModelContainer.make(storeURL: url, inMemory: false))
        let reloaded = try XCTUnwrap(try again.fetch(FetchDescriptor<TodoTask>()).first { $0.title == "Wäsche" })
        XCTAssertEqual(reloaded.recurrence, .weekly)
        XCTAssertEqual(reloaded.nextDue, "2026-12-19")
        XCTAssertEqual(try again.fetchCount(FetchDescriptor<TaskCompletion>()), 1)
    }
}
