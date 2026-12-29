#if DEBUG
import Supabase
import SwiftData
import XCTest
@testable import Elyra_Vita

// MARK: - Regeln, Liste, Zeile, Erinnerung, Uhr

/// Einmalige Aufgaben mit Punkten: ein Haken, danach erledigt; mit Datum ab
/// dem Tag dran, ohne Datum nie.
@MainActor
final class OnceRulesTests: XCTestCase {
    private let berlin: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    private func makeList(points: Bool = true) -> TodoList {
        let list = TodoList(name: "Haushalt")
        list.countsPoints = points
        return list
    }

    private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        berlin.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    /// Wie der Editor: erst das Datum, dann der Plan.
    private func once(_ title: String, in list: TodoList, day: Int? = nil, points: Int = 3, reminder: Int? = nil,
                      today: String = "2026-12-14") -> TodoTask {
        let task = TodoTask(listID: list.id, title: title)
        task.update(dueDate: day.map { date($0) })
        task.updateSchedule(recurrence: .once, weekdays: 0, intervalDays: 1, points: points, reminderMinutes: reminder,
                            today: today)
        return task
    }

    private func completion(_ task: TodoTask, at date: Date, by user: UUID? = nil) -> TaskCompletion {
        let done = TaskCompletion(householdID: UUID(), listID: task.listID, taskID: task.id)
        done.doneOn = PlainDay.string(from: date, calendar: berlin)
        done.dueOn = task.nextDue ?? done.doneOn
        done.userID = user
        done.points = task.points
        done.createdAt = date
        return done
    }

    func testPlan() {
        let list = makeList()
        let desk = once("Schreibtisch aufbauen", in: list, reminder: 540)
        XCTAssertEqual(TodoRecurrence(rawValue: "once"), .once)
        XCTAssertEqual(desk.recurrence.title, "Einmalig")
        XCTAssertEqual(desk.nextDue, "2026-12-14", "Beginn des Plans")
        XCTAssertNil(desk.dueDate)
        XCTAssertNil(desk.reminderMinutes, "ohne Datum keine Erinnerung")
        XCTAssertNil(desk.sortDate)
        XCTAssertFalse(desk.isRecurring)
        XCTAssertTrue(desk.hasPointsPlan)
        XCTAssertTrue(desk.isChore(in: list))
        XCTAssertFalse(desk.isChore(in: makeList(points: false)), "ohne Punkte eine gewöhnliche Aufgabe")
        XCTAssertEqual(ChoreFormat.schedule(of: desk), "Einmalig")
        XCTAssertFalse(TodoRecurrenceRules.canSkip(recurrence: .once, nextDue: "2026-12-01", today: "2026-12-16"))
        XCTAssertTrue(TodoRecurrenceRules.canComplete(recurrence: .once, intervalDays: 1, weekdays: 0,
                                                      nextDue: "2026-12-20", today: "2026-12-16"),
                      "auch vor dem Beginn des Plans oder dem Datum")
        XCTAssertEqual(TodoRecurrenceRules.following(recurrence: .once, intervalDays: 1, weekdays: 0,
                                                     nextDue: "2026-12-14", doneOn: "2026-12-16"), "2026-12-14")

        let shelf = once("Regal", in: list, day: 19, reminder: 600)
        XCTAssertEqual(shelf.reminderMinutes, 600)
        XCTAssertEqual(shelf.onceDay(calendar: berlin), "2026-12-19")
        XCTAssertEqual(shelf.sortDate, date(19))

        // Gleiche Art noch einmal gespeichert: Plan und „erledigt“ bleiben, wie der Server sie führt.
        shelf.isCompleted = true
        shelf.updateSchedule(recurrence: .once, weekdays: 0, intervalDays: 1, points: 5, reminderMinutes: 600,
                             today: "2026-12-20")
        XCTAssertEqual(shelf.nextDue, "2026-12-14")
        XCTAssertTrue(shelf.isCompleted)
        XCTAssertEqual(shelf.points, 5)
        XCTAssertEqual(shelf.dueDate, date(19), "das Datum bleibt")

        // Andere Art: wiederkehrend ohne Datum; zurück auf einmalig beginnt offen.
        shelf.updateSchedule(recurrence: .weekly, weekdays: WeekdayMask.of([1]), intervalDays: 1, points: 2,
                             reminderMinutes: nil, today: "2026-12-20")
        XCTAssertFalse(shelf.isCompleted)
        XCTAssertNil(shelf.dueDate)
        shelf.isCompleted = true
        shelf.updateSchedule(recurrence: .once, weekdays: 0, intervalDays: 1, points: 2, reminderMinutes: nil,
                             today: "2026-12-21")
        XCTAssertFalse(shelf.isCompleted)
        XCTAssertEqual(shelf.nextDue, "2026-12-21")
        XCTAssertNil(shelf.weekday)
        XCTAssertEqual(shelf.weekdays, 0)
    }

    func testUploadValidation() throws {
        let list = makeList()
        let desk = once("Schreibtisch", in: list, day: 19)
        let row = try XCTUnwrap(SyncLocalStore.rowsInMemory(desk))
        XCTAssertEqual(row.bool("once"), true)
        XCTAssertEqual(row.string("recurrence"), "once")
        XCTAssertEqual(row["cooldown_minutes"], .null)
        XCTAssertNotEqual(row["due_date"], .null)
        XCTAssertTrue(TodoRecurrenceRules.isValidTaskRow(row))

        var missing = row
        missing["once"] = nil
        XCTAssertFalse(TodoRecurrenceRules.isValidTaskRow(missing), "nur an einen Server, der die Art kennt")
        var weekday = row
        weekday["weekday"] = .int(3)
        XCTAssertFalse(TodoRecurrenceRules.isValidTaskRow(weekday))

        let weekly = TodoTask(listID: list.id, title: "Müll")
        weekly.updateSchedule(recurrence: .weekly, weekdays: WeekdayMask.of([1]), intervalDays: 1, points: 1,
                              reminderMinutes: nil, today: "2026-12-14")
        var weeklyRow = try XCTUnwrap(SyncLocalStore.rowsInMemory(weekly))
        XCTAssertEqual(weeklyRow["once"], .null)
        XCTAssertTrue(TodoRecurrenceRules.isValidTaskRow(weeklyRow))
        weeklyRow["once"] = .bool(true)
        XCTAssertFalse(TodoRecurrenceRules.isValidTaskRow(weeklyRow), "Kennzeichen nur bei einmalig")
        // Ein Server ohne die Art bekommt die Spalte nicht.
        XCTAssertNil(SyncLocalStore.row(row, in: .todoTasks, format: 4)["once"])
        XCTAssertNotNil(SyncLocalStore.row(row, in: .todoTasks, format: 5)["once"])
    }

    /// Ohne Datum unter „Einmalig“, mit Datum ab dem Tag bei den fälligen,
    /// vorher bei den kommenden; erledigt am selben Tag bei den heutigen Haken,
    /// danach bei den erledigten.
    func testSections() {
        let list = makeList()
        let me = UUID()
        let desk = once("Schreibtisch", in: list)
        let shelf = once("Regal", in: list, day: 19)
        let lamp = once("Lampe", in: list, day: 16)
        let blinds = once("Rollo", in: list, day: 12)
        let doneToday = once("Bild", in: list)
        let doneBefore = once("Spiegel", in: list)
        doneBefore.update(isCompleted: true)
        let ticks = [completion(doneToday, at: date(16, 9), by: me), completion(doneBefore, at: date(15, 9), by: me)]
        let ordinary = TodoTask(listID: list.id, title: "Glühbirne")
        let tasks = [desk, shelf, lamp, blinds, doneToday, doneBefore, ordinary]

        let groups = ChoreDayGroups(tasks, in: list, completions: ticks, today: "2026-12-16")
        XCTAssertEqual(groups.once.map(\.title), ["Schreibtisch"])
        XCTAssertEqual(groups.later.map(\.title), ["Regal"])
        XCTAssertEqual(groups.due.map(\.title), ["Lampe", "Rollo"])
        XCTAssertEqual(groups.doneToday.map(\.title), ["Bild"], "heute abgehakt, auch bevor der Abgleich „erledigt“ bringt")
        XCTAssertEqual(groups.other.map(\.title), ["Glühbirne"])
        XCTAssertEqual(groups.openCount, 3, "Einmalig ohne Datum zählt nicht bei „offen“")
        XCTAssertEqual(groups.ticks(completions: ticks, me: me, today: "2026-12-16").map(\.task.title), ["Bild"])

        // Am Tag danach steht die erledigte bei den erledigten, nicht mehr bei den offenen.
        let index = TaskCompletionIndex(ticks)
        XCTAssertFalse(TodoListContent.isFinishedOnce(doneToday, completions: index[doneToday.id], today: "2026-12-16"))
        XCTAssertTrue(TodoListContent.isFinishedOnce(doneToday, completions: index[doneToday.id], today: "2026-12-17"))
        XCTAssertTrue(TodoListContent.isFinishedOnce(doneBefore, completions: index[doneBefore.id], today: "2026-12-16"))
        XCTAssertFalse(TodoListContent.isFinishedOnce(desk, completions: [], today: "2026-12-16"))
        let content = TodoListContent(list: list, tasks: tasks, completions: [])
        XCTAssertTrue(content.completed.contains { $0.id == doneBefore.id })
        XCTAssertFalse(content.open.contains { $0.id == doneBefore.id })
        XCTAssertTrue(content.tasks(in: .anytime).contains { $0.id == desk.id })
        // Eben erledigt: heute unter „Erledigt“, an einem späteren Tag bei den früheren.
        XCTAssertTrue(content.completedToday.contains { $0.id == doneBefore.id })
        let later = TodoListContent(list: list, tasks: tasks, completions: [], today: "2099-01-01")
        XCTAssertTrue(later.completedEarlier.contains { $0.id == doneBefore.id })
        XCTAssertTrue(later.completedToday.isEmpty)
    }

    func testRowState() {
        let list = makeList()
        let me = UUID()
        let lamp = once("Lampe", in: list, day: 14)
        let open = ChoreRowState.make(for: lamp, completions: [], me: me, isWorking: false, skipping: true,
                                      now: date(16, 10), calendar: berlin)
        XCTAssertTrue(open.isOnce)
        XCTAssertTrue(open.isOverdue, "nach dem Datum überfällig")
        XCTAssertFalse(open.isDoneForCurrentDue)
        XCTAssertFalse(open.canSkip, "kein Auslassen")
        XCTAssertEqual(lamp.choreDueDate, Calendar.current.startOfDay(for: date(14)))

        let onDay = ChoreRowState.make(for: lamp, completions: [], me: me, isWorking: false,
                                       now: date(14, 10), calendar: berlin)
        XCTAssertFalse(onDay.isOverdue, "am Tag selbst nur fällig")
        let desk = once("Schreibtisch", in: list)
        XCTAssertFalse(ChoreRowState.make(for: desk, completions: [], me: me, isWorking: false,
                                          now: date(30, 10), calendar: berlin).isOverdue, "ohne Datum nie überfällig")
        XCTAssertNil(desk.choreDueDate)

        // Abgehakt: erledigt, heute zurücknehmbar; am nächsten Tag erledigt mit „zuletzt“.
        let tick = completion(lamp, at: date(16, 9), by: me)
        let done = ChoreRowState.make(for: lamp, completions: [tick], me: me, isWorking: false,
                                      now: date(16, 10), calendar: berlin)
        XCTAssertTrue(done.isDoneForCurrentDue)
        XCTAssertFalse(done.isOverdue)
        XCTAssertEqual(done.doneToday?.id, tick.id)
        XCTAssertEqual(done.undoable?.id, tick.id)
        lamp.update(isCompleted: true)
        let later = ChoreRowState.make(for: lamp, completions: [tick], me: me, isWorking: false,
                                       now: date(17, 10), calendar: berlin)
        XCTAssertTrue(later.isDoneForCurrentDue)
        XCTAssertNil(later.doneToday)
        XCTAssertEqual(later.undoable?.id, tick.id, "noch innerhalb von 48 Stunden")
    }

    func testReminderOnlyWithDateWhileOpen() throws {
        let list = makeList()
        let shelf = once("Regal", in: list, day: 19, reminder: 600)
        let desk = once("Schreibtisch", in: list, reminder: 600)
        desk.reminderMinutes = 600 // so etwa von einem anderen Gerät
        let planned = ChoreReminders.plan(tasks: [shelf, desk], lists: [list], completions: [], now: date(16, 7),
                                          calendar: berlin)
        let only = try XCTUnwrap(planned.first)
        XCTAssertEqual(planned.count, 1)
        XCTAssertEqual(only.taskID, shelf.id)
        XCTAssertEqual(only.date, date(19, 10))
        XCTAssertEqual(only.day, shelf.nextDue, "wie `due_on` des Hakens, damit ein Push sie zurückzieht")

        XCTAssertTrue(ChoreReminders.plan(tasks: [shelf], lists: [list], completions: [completion(shelf, at: date(16, 8))],
                                          now: date(16, 9), calendar: berlin).isEmpty, "erledigt: keine Erinnerung")
        XCTAssertTrue(ChoreReminders.plan(tasks: [shelf], lists: [list], completions: [], now: date(19, 11),
                                          calendar: berlin).isEmpty, "Uhrzeit vorbei")
    }

    func testWatchItemsAndSections() throws {
        let list = makeList()
        let me = UUID()
        let desk = once("Schreibtisch", in: list, points: 5)
        let shelf = once("Regal", in: list, day: 19)
        let lamp = once("Lampe", in: list, day: 16)
        let picture = once("Bild", in: list)
        let mirror = once("Spiegel", in: list)
        mirror.update(isCompleted: true)
        let ticks = [completion(picture, at: date(16, 9), by: me), completion(mirror, at: date(15, 9), by: me)]
        let today = PlainDay.string(from: date(16, 12))
        let items = WatchListIntake.choreItems([desk, shelf, lamp, picture, mirror], completions: ticks, today: today,
                                               me: me, now: date(16, 12))
        let byTitle = Dictionary(uniqueKeysWithValues: items.map { ($0.title, $0) })
        XCTAssertNil(byTitle["Spiegel"], "erledigt und nicht heute: nicht mehr auf der Uhr")
        let deskItem = try XCTUnwrap(byTitle["Schreibtisch"])
        XCTAssertTrue(deskItem.isOnce)
        XCTAssertTrue(deskItem.isUndatedOnce)
        XCTAssertEqual(deskItem.nextDue, WatchChoreItem.onDemandDue, "eine ältere Uhr zeigt sie nie als fällig")
        XCTAssertLessThanOrEqual(deskItem.earliest, today)
        XCTAssertEqual(try XCTUnwrap(byTitle["Regal"]).nextDue, shelf.onceDay())
        let pictureItem = try XCTUnwrap(byTitle["Bild"])
        XCTAssertTrue(pictureItem.isDone)
        XCTAssertEqual(pictureItem.lastDoneOn, today)
        XCTAssertEqual(pictureItem.todayTicks?.map(\.canUndo), [true])

        let sections = WatchChoreSections(items, item: { $0 }, isDone: \.isDone,
                                          isOpen: { WatchChoreDay.isDue($0.nextDue, today: today) },
                                          isDoneToday: { $0.lastDoneOn == today })
        XCTAssertEqual(sections.once.map(\.title), ["Schreibtisch"])
        XCTAssertEqual(sections.due.map(\.title), ["Lampe"])
        XCTAssertEqual(sections.later.map(\.title), ["Regal"])
        XCTAssertEqual(sections.doneToday.map(\.title), ["Bild"])

        // Eine ältere Uhr ohne das neue Feld liest den Stand trotzdem.
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(deskItem)) as? [String: Any])
        legacy["once"] = nil
        let decoded = try JSONDecoder().decode(WatchChoreItem.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertFalse(decoded.isOnce)
        XCTAssertFalse(WatchChoreDay.isDue(decoded.nextDue, today: today))
    }

    /// Auf „Heute“: einmalige mit Datum nur als Aufgabe mit Punkten, nicht
    /// zusätzlich als gewöhnliche mit Datum; ohne Datum nie.
    func testTodayCard() {
        let list = makeList()
        let lamp = once("Lampe", in: list, day: 16)
        let desk = once("Schreibtisch", in: list)
        let ordinary = TodoTask(listID: list.id, title: "Glühbirne", dueDate: date(16))
        let tasks = [lamp, desk, ordinary]
        let due = TodayAgenda.dueTasks(tasks, lists: [list], on: date(16, 12), calendar: berlin)
        XCTAssertEqual(due.map(\.title), ["Glühbirne"])
        let chores = TodayAgenda.dueChores(tasks, lists: [list], completions: [], today: "2026-12-16")
        XCTAssertEqual(chores.map(\.task.title), ["Lampe"])

        let tick = completion(desk, at: date(16, 9))
        let afterTick = TodayAgenda.dueChores(tasks, lists: [list], completions: [tick], today: "2026-12-16")
        XCTAssertFalse(afterTick.contains { $0.task.id == desk.id }, "ohne Datum auch erledigt nicht auf Heute")
    }
}

// MARK: - Abhaken, Uhr, Abgleich, ältere App-Stände

@MainActor
final class OnceSyncTests: XCTestCase {
    private let anna = UUID()
    private let sophie = UUID()
    private let household = UUID()
    private let today = PlainDay.string(from: .now)

    private func serverRow(_ server: FakeSyncBackend, _ id: UUID) throws -> SyncRow {
        try XCTUnwrap(server.tables[.todoTasks]?[SyncFormat.key(id)])
    }

    /// Eine geteilte Punkte-Liste mit einer einmaligen Aufgabe auf beiden Geräten.
    private func sharedDesk() async throws -> (FakeSyncBackend, Device, Device, TodoTask) {
        let server = FakeSyncBackend()
        server.addMember(anna, to: household)
        server.addMember(sophie, to: household)
        let a = try Device(backend: server, user: anna)
        let s = try Device(backend: server, user: sophie)
        try await a.sync()
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        let task = TodoTask(listID: list.id, title: "Schreibtisch aufbauen")
        task.updateSchedule(recurrence: .once, weekdays: 0, intervalDays: 1, points: 5, reminderMinutes: nil,
                            today: today)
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
        try await s.sync()
        return (server, a, s, try XCTUnwrap(a.tasks().first))
    }

    /// Ein Haken bringt die Punkte, danach ist die Aufgabe überall erledigt
    /// und lässt sich nicht noch einmal abhaken.
    func testCompletesOnceThenDone() async throws {
        let (server, a, s, desk) = try await sharedDesk()
        XCTAssertEqual(desk.recurrence, .once)
        let actions = ChoreActions(backend: FakeChoreBackend(server: server, user: anna, today: today),
                                   isSignedIn: { true }) {}
        let done = await actions.complete(desk, in: a.context)
        XCTAssertTrue(done, actions.errorMessage ?? "")
        XCTAssertEqual(server.completionRows.count, 1)
        XCTAssertEqual(server.completionRows.values.first?.int("points"), 5)
        XCTAssertEqual(try serverRow(server, desk.id).bool("is_completed"), true)

        // Gleich danach noch einmal: schon erledigt, ohne Anfrage an den Server.
        let again = await actions.complete(desk, in: a.context)
        XCTAssertFalse(again)
        XCTAssertEqual(actions.errorMessage, "Das ist schon erledigt.")

        // Sophie hat den alten Stand: Der Server lehnt ab, die Punkte zählen einmal.
        let sophiesDesk = try XCTUnwrap(s.tasks().first)
        XCTAssertFalse(sophiesDesk.isCompleted)
        let sophies = ChoreActions(backend: FakeChoreBackend(server: server, user: sophie, today: today),
                                   isSignedIn: { true }) {}
        let late = await sophies.complete(sophiesDesk, in: s.context)
        XCTAssertFalse(late)
        XCTAssertEqual(sophies.errorMessage, ChoreMessages.text(forServerMessage: "already done"))
        XCTAssertEqual(server.completionRows.count, 1)

        try await a.sync()
        try await s.sync()
        XCTAssertTrue(desk.isCompleted)
        XCTAssertTrue(try XCTUnwrap(s.tasks().first).isCompleted)
        XCTAssertEqual(desk.nextDue, today, "Abhaken ändert den Plan nicht")

        // Ein Upload nach dem Bearbeiten (Titel) öffnet sie nicht wieder.
        desk.update(title: "Schreibtisch im Büro aufbauen")
        try a.context.save()
        try await a.sync()
        XCTAssertEqual(try serverRow(server, desk.id).bool("is_completed"), true)
        XCTAssertEqual(try serverRow(server, desk.id).string("title"), "Schreibtisch im Büro aufbauen")
    }

    /// Zurücknehmen öffnet die Aufgabe wieder; danach geht der Haken erneut.
    func testUndoReopens() async throws {
        let (server, a, s, desk) = try await sharedDesk()
        let actions = ChoreActions(backend: FakeChoreBackend(server: server, user: anna, today: today),
                                   isSignedIn: { true }) {}
        _ = await actions.complete(desk, in: a.context)
        try await a.sync()
        let completion = try XCTUnwrap(try a.context.fetch(FetchDescriptor<TaskCompletion>()).first)
        let undone = await actions.undo(completion, in: a.context)
        XCTAssertTrue(undone, actions.errorMessage ?? "")
        XCTAssertEqual(try serverRow(server, desk.id).bool("is_completed"), false)
        try await a.sync()
        XCTAssertFalse(desk.isCompleted)

        try await s.sync()
        let sophiesDesk = try XCTUnwrap(s.tasks().first)
        let sophies = ChoreActions(backend: FakeChoreBackend(server: server, user: sophie, today: today),
                                   isSignedIn: { true }) {}
        let done = await sophies.complete(sophiesDesk, in: s.context)
        XCTAssertTrue(done, sophies.errorMessage ?? "")
        XCTAssertEqual(server.completionRows.values.filter { !$0.isDeleted }.count, 1)
    }

    /// Von der Uhr: Sie schickt das Datum der Aufgabe (oder ohne Datum
    /// `onDemandDue`); das iPhone nimmt für den Server den Beginn des Plans.
    func testWatchTick() async throws {
        let (server, a, _, desk) = try await sharedDesk()
        let intake = WatchChoreIntake(backend: FakeChoreBackend(server: server, user: anna, today: today),
                                      isSignedIn: { true }) {}
        let tap = WatchChoreRequest(taskID: desk.id, expectedDue: WatchChoreItem.onDemandDue, doneOn: today)
        var replies: [WatchChoreReply] = []
        await intake.complete(tap, in: a.context) { replies.append($0) }
        XCTAssertEqual(replies.map(\.outcome), [.done])
        XCTAssertEqual(server.completionRows.count, 1)
        XCTAssertEqual(server.completionRows.values.first?.string("due_on"), desk.nextDue)

        // Ein zweiter Tipp (neue ID) wird abgelehnt, derselbe noch einmal zählt nicht doppelt.
        let second = WatchChoreRequest(taskID: desk.id, expectedDue: "2026-12-30", doneOn: today)
        replies = []
        await intake.complete(second, in: a.context) { replies.append($0) }
        await intake.complete(tap, in: a.context) { replies.append($0) }
        XCTAssertEqual(replies.map(\.outcome), [.failed, .done])
        XCTAssertEqual(server.completionRows.count, 1)
    }

    /// Eine App, die „einmalig“ nicht kennt, speichert die Aufgabe als
    /// gewöhnliche (ohne `once`): Der Server behält Plan und „erledigt“, Titel
    /// und Datum gelten.
    func testOldAppCannotDestroyThePlan() async throws {
        let (server, a, _, desk) = try await sharedDesk()
        var row = try serverRow(server, desk.id).filter {
            !["once", "change_seq", "updated_at", "deleted_at"].contains($0.key)
        }
        row["title"] = .string("Schreibtisch aufbauen (Büro)")
        row["recurrence"] = .string("none")
        row["next_due"] = .null
        row["is_completed"] = .bool(true)
        row["due_date"] = SyncFormat.timestamp(.now)
        try await server.backend(for: sophie).upsert([row], into: .todoTasks)

        let stored = try serverRow(server, desk.id)
        XCTAssertEqual(stored.string("recurrence"), "once")
        XCTAssertEqual(stored.bool("once"), true)
        XCTAssertEqual(stored.bool("is_completed"), false, "Abhaken nur über den Server")
        XCTAssertEqual(stored.string("next_due"), today)
        let report = try await a.sync()
        XCTAssertEqual(report.uploaded, 0)
        XCTAssertEqual(desk.title, "Schreibtisch aufbauen (Büro)")
        XCTAssertEqual(desk.recurrence, .once)
        XCTAssertNotNil(desk.dueDate)

        // Erledigt bleibt erledigt, auch wenn eine alte App „offen“ hochlädt.
        let actions = ChoreActions(backend: FakeChoreBackend(server: server, user: anna, today: today),
                                   isSignedIn: { true }) {}
        _ = await actions.complete(desk, in: a.context)
        var reopen = try serverRow(server, desk.id).filter { !["once", "change_seq", "updated_at"].contains($0.key) }
        reopen["recurrence"] = .string("none")
        reopen["is_completed"] = .bool(false)
        try await server.backend(for: sophie).upsert([reopen], into: .todoTasks)
        XCTAssertEqual(try serverRow(server, desk.id).bool("is_completed"), true)
    }

    // MARK: Abgleich

    /// Server mit „bei Bedarf“, aber ohne „einmalig“; zwei Geräte desselben Kontos.
    private func twoDevicesBeforeTheMigration() async throws -> (FakeSyncBackend, Device, Device, TodoTask) {
        let server = FakeSyncBackend()
        server.supportsOnce = false
        let a = try Device(backend: server, user: anna)
        let b = try Device(backend: server, user: anna)
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        a.context.insert(list)
        let task = TodoTask(listID: list.id, title: "Schreibtisch")
        a.context.insert(task)
        try a.context.save()
        try await a.sync()
        try await b.sync()
        return (server, a, b, task)
    }

    func testWithoutServerSupportNothingChanges() async throws {
        let (server, a, _, task) = try await twoDevicesBeforeTheMigration()
        XCTAssertEqual(a.engine.store.load().format, 4)
        XCTAssertFalse(a.engine.store.load().includesOnce)
        XCTAssertNil(try serverRow(server, task.id)["once"], "Die Spalte geht nicht an einen Server ohne sie")
        // Eine einmalige mit Punkten (nur denkbar, wenn sie trotzdem entsteht) bleibt auf dem Gerät.
        task.updateSchedule(recurrence: .once, weekdays: 0, intervalDays: 1, points: 1, reminderMinutes: nil,
                            today: today)
        try a.context.save()
        let report = try await a.sync()
        XCTAssertEqual(report.uploaded, 0)
        XCTAssertEqual(try serverRow(server, task.id).string("recurrence"), "none")
    }

    /// Nach dem Update der App und der Migration: Nichts geht fälschlich hoch,
    /// „einmalig“ vom anderen Gerät kommt an; bestehende gewöhnliche Aufgaben
    /// bleiben gewöhnlich.
    func testUpgradeUploadsNothingAndCarriesTheKind() async throws {
        let (server, a, b, task) = try await twoDevicesBeforeTheMigration()
        server.supportsOnce = true

        let first = try await b.sync()
        XCTAssertEqual(first.uploaded, 0, "Beim Umstieg darf nichts hochgehen")
        XCTAssertEqual(b.engine.store.load().format, SyncState.currentFormat)
        XCTAssertEqual(try serverRow(server, task.id).string("recurrence"), "none")
        let mine = try XCTUnwrap(b.tasks().first)
        XCTAssertEqual(mine.recurrence, TodoRecurrence.none)
        mine.updateSchedule(recurrence: .once, weekdays: 0, intervalDays: 1, points: 4, reminderMinutes: nil,
                            today: today)
        try b.context.save()
        let upload = try await b.sync()
        XCTAssertEqual(upload.uploaded, 1)
        let row = try serverRow(server, task.id)
        XCTAssertEqual(row.string("recurrence"), "once")
        XCTAssertEqual(row.bool("once"), true)

        let report = try await a.sync()
        XCTAssertEqual(report.uploaded, 0)
        XCTAssertEqual(try XCTUnwrap(a.tasks().first).recurrence, .once)
        let quiet = try await a.sync()
        XCTAssertEqual(quiet, SyncReport())
    }

    /// Vor dem Umstieg hier geändert (nur der Titel): Die Änderung geht hoch,
    /// „einmalig“ von den anderen bleibt.
    func testPendingEditFromBeforeTheUpgradeKeepsTheKind() async throws {
        let (server, a, b, task) = try await twoDevicesBeforeTheMigration()
        try XCTUnwrap(a.tasks().first).update(title: "Schreibtisch aufbauen")
        try a.context.save()

        server.supportsOnce = true
        try await b.sync()
        try XCTUnwrap(b.tasks().first)
            .updateSchedule(recurrence: .once, weekdays: 0, intervalDays: 1, points: 2, reminderMinutes: nil,
                            today: today)
        try b.context.save()
        try await b.sync()

        let report = try await a.sync()
        XCTAssertEqual(report.uploaded, 1)
        let row = try serverRow(server, task.id)
        XCTAssertEqual(row.string("title"), "Schreibtisch aufbauen")
        XCTAssertEqual(row.string("recurrence"), "once")
        XCTAssertEqual(try a.tasks().first?.recurrence, .once)
        XCTAssertTrue(a.engine.store.load().pendingOnceMerge.isEmpty)
    }
}
#endif
