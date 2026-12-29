#if DEBUG
import SwiftData
import XCTest
@testable import Elyra_Vita

// MARK: - Regeln

final class SkipRulesTests: XCTestCase {
    private func weekly(_ days: [Int], due: String, today: String) -> String? {
        TodoRecurrenceRules.afterSkip(
            recurrence: .weekly, intervalDays: 1, weekdays: WeekdayMask.of(days), nextDue: due, today: today
        )
    }

    private func interval(_ days: Int, due: String, today: String) -> String? {
        TodoRecurrenceRules.afterSkip(recurrence: .interval, intervalDays: days, weekdays: 0, nextDue: due, today: today)
    }

    // 2026-12-16 ist ein Mittwoch.

    func testGesternVergessenHeuteNormalDran() {
        XCTAssertEqual(weekly(Array(1 ... 7), due: "2026-12-15", today: "2026-12-16"), "2026-12-16")
        XCTAssertEqual(interval(1, due: "2026-12-15", today: "2026-12-16"), "2026-12-16")
    }

    func testHeuteAusgelassenNaechsterPlantag() {
        XCTAssertEqual(weekly(Array(1 ... 7), due: "2026-12-16", today: "2026-12-16"), "2026-12-17")
        XCTAssertEqual(weekly([3], due: "2026-12-16", today: "2026-12-16"), "2026-12-23")
        XCTAssertEqual(weekly([1, 3, 5], due: "2026-12-16", today: "2026-12-16"), "2026-12-18")
        XCTAssertEqual(interval(2, due: "2026-12-16", today: "2026-12-16"), "2026-12-18")
    }

    func testUeberfaelligOhnePlantagHeuteNaechsterNachHeute() {
        // Nur dienstags: gestern vergessen, nächste Woche wieder.
        XCTAssertEqual(weekly([2], due: "2026-12-15", today: "2026-12-16"), "2026-12-22")
        // Montag vergessen, Mittwoch ist kein Plantag, Freitag schon.
        XCTAssertEqual(weekly([1, 5], due: "2026-12-14", today: "2026-12-16"), "2026-12-18")
        // Alle 3 Tage: gestern fällig, Plantage gestern + 3 = übermorgen.
        XCTAssertEqual(interval(3, due: "2026-12-15", today: "2026-12-16"), "2026-12-18")
        // Lange liegen geblieben: der erste Plantag ab heute.
        XCTAssertEqual(interval(3, due: "2026-12-10", today: "2026-12-16"), "2026-12-16")
        XCTAssertEqual(interval(4, due: "2026-12-10", today: "2026-12-16"), "2026-12-18")
    }

    func testNurFaelligeRundenMitTagOderAbstand() {
        XCTAssertTrue(TodoRecurrenceRules.canSkip(recurrence: .weekly, nextDue: "2026-12-16", today: "2026-12-16"))
        XCTAssertTrue(TodoRecurrenceRules.canSkip(recurrence: .interval, nextDue: "2026-12-14", today: "2026-12-16"))
        XCTAssertFalse(TodoRecurrenceRules.canSkip(recurrence: .weekly, nextDue: "2026-12-17", today: "2026-12-16"))
        XCTAssertFalse(TodoRecurrenceRules.canSkip(recurrence: .perWeek, nextDue: "2026-12-14", today: "2026-12-16"))
        XCTAssertFalse(TodoRecurrenceRules.canSkip(recurrence: .perMonth, nextDue: "2026-12-01", today: "2026-12-16"))
        XCTAssertFalse(TodoRecurrenceRules.canSkip(recurrence: .none, nextDue: "2026-12-16", today: "2026-12-16"))
        XCTAssertEqual(
            ChoreMessages.text(forServerMessage: "task cannot be skipped"), "Diese Aufgabe lässt sich nicht auslassen."
        )
    }
}

// MARK: - Anzeige

@MainActor
final class SkipDisplayTests: XCTestCase {
    private let me = UUID()

    private func chore(_ list: TodoList, _ title: String, due: String, recurrence: TodoRecurrence = .interval) -> TodoTask {
        let task = TodoTask(listID: list.id, title: title)
        task.recurrence = recurrence
        task.nextDue = due
        if recurrence.isCount { task.timesPerPeriod = 2 }
        return task
    }

    private func entry(_ task: TodoTask, due: String, done: String, points: Int, by user: UUID? = nil) -> TaskCompletion {
        let completion = TaskCompletion(householdID: UUID(), listID: task.listID, taskID: task.id)
        completion.userID = user ?? me
        completion.dueOn = due
        completion.doneOn = done
        completion.points = points
        return completion
    }

    private func pointsList() -> TodoList {
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        return list
    }

    func testGesternAusgelassenHeuteDranNichtErledigtHeute() {
        let list = pointsList()
        // Der Server hat die Fälligkeit schon auf heute gesetzt.
        let walk = chore(list, "Gassi", due: "2026-12-16")
        let skipped = entry(walk, due: "2026-12-15", done: "2026-12-16", points: 0)
        let groups = ChoreDayGroups([walk], in: list, completions: [skipped], today: "2026-12-16")
        XCTAssertEqual(groups.due.map(\.title), ["Gassi"])
        XCTAssertTrue(groups.doneToday.isEmpty)

        let state = ChoreRowState.make(
            for: walk, completions: [skipped], me: me, isWorking: false, skipping: true,
            now: PlainDay.date(from: "2026-12-16")!.addingTimeInterval(3600)
        )
        XCTAssertNil(state.doneToday, "ausgelassen ist keine Erledigung von heute")
        XCTAssertNil(state.last, "„Zuletzt“ nennt nur echte Haken")
        XCTAssertFalse(state.isDoneForCurrentDue)
        XCTAssertTrue(state.canSkip, "die Runde von heute lässt sich auch auslassen")
    }

    func testOhneServerUnterstuetzungKeinAuslassen() {
        let list = pointsList()
        let walk = chore(list, "Gassi", due: "2026-12-15")
        let now = PlainDay.date(from: "2026-12-16")!.addingTimeInterval(3600)
        let without = ChoreRowState.make(for: walk, completions: [], me: me, isWorking: false, now: now)
        XCTAssertFalse(without.canSkip)
        let with = ChoreRowState.make(for: walk, completions: [], me: me, isWorking: false, skipping: true, now: now)
        XCTAssertTrue(with.canSkip)
        XCTAssertTrue(with.isOverdue)
    }

    func testKeinAuslassenFuerKommendeRundenUndAnzahl() {
        let list = pointsList()
        let now = PlainDay.date(from: "2026-12-16")!.addingTimeInterval(3600)
        let tomorrow = chore(list, "Bad", due: "2026-12-17")
        let counted = chore(list, "Saugen", due: "2026-12-14", recurrence: .perWeek)
        XCTAssertFalse(ChoreRowState.make(for: tomorrow, completions: [], me: me, isWorking: false, skipping: true, now: now).canSkip)
        XCTAssertFalse(ChoreRowState.make(for: counted, completions: [], me: me, isWorking: false, skipping: true, now: now).canSkip)
    }

    func testAusgelassenBisZumAbgleichWederUeberfaelligNochNochmal() {
        let list = pointsList()
        let walk = chore(list, "Gassi", due: "2026-12-15")
        let skipped = entry(walk, due: "2026-12-15", done: "2026-12-16", points: 0)
        let state = ChoreRowState.make(
            for: walk, completions: [skipped], me: me, isWorking: false, skipping: true,
            now: PlainDay.date(from: "2026-12-16")!.addingTimeInterval(3600)
        )
        XCTAssertFalse(state.isOverdue)
        XCTAssertFalse(state.canSkip)
        XCTAssertFalse(state.isDoneForCurrentDue, "nicht als „Erledigt“ zeigen")
    }

    func testWertungZaehltAusgelassenesNicht() {
        let list = pointsList()
        let walk = chore(list, "Gassi", due: "2026-12-16")
        let completions = [
            entry(walk, due: "2026-12-14", done: "2026-12-14", points: 3),
            entry(walk, due: "2026-12-15", done: "2026-12-16", points: 0),
        ]
        let month = ChoreScoreboard.month("2026-12", completions: completions, members: [me])
        XCTAssertEqual(month.standings.first?.points, 3)
        XCTAssertEqual(month.standings.first?.count, 1)
        let onlySkipped = [entry(walk, due: "2026-11-30", done: "2026-11-30", points: 0)]
        XCTAssertTrue(ChoreScoreboard.monthKeys(of: onlySkipped).isEmpty)
    }

    func testUhrSiehtAusgelassenesNichtAlsErledigt() {
        let list = pointsList()
        let walk = chore(list, "Gassi", due: "2026-12-16")
        walk.intervalDays = 1
        let skipped = entry(walk, due: "2026-12-15", done: "2026-12-16", points: 0)
        let items = WatchListIntake.choreItems([walk], completions: [skipped], today: "2026-12-16")
        XCTAssertEqual(items.first?.isDone, false)
        XCTAssertNil(items.first?.lastDoneOn)
        XCTAssertEqual(items.first?.earliest, "2026-12-16")
    }

    func testAbgleichMachtAusgelassenZuNullPunkten() throws {
        let context = ModelContext(try TestStore.inMemory())
        let id = UUID()
        let row: SyncRow = [
            "id": .string(SyncFormat.key(id)), "household_id": .string(SyncFormat.key(UUID())),
            "list_id": .string(SyncFormat.key(UUID())), "task_id": .string(SyncFormat.key(UUID())),
            "user_id": .string(SyncFormat.key(me)), "title": .string("Gassi"), "points": .int(0),
            "skipped": .bool(true), "due_on": .string("2026-12-15"), "done_on": .string("2026-12-16"),
            "next_due_set": .string("2026-12-16"), "created_at": SyncFormat.timestamp(.now), "deleted_at": .null,
        ]
        try SyncLocalStore.applyCompletion(row, in: context)
        let stored = try XCTUnwrap(context.fetch(FetchDescriptor<TaskCompletion>()).first)
        XCTAssertTrue(stored.isSkipped)
        XCTAssertEqual(stored.points, 0)
    }
}

// MARK: - Server und Abgleich

@MainActor
final class SkipTaskSyncTests: XCTestCase {
    private let anna = UUID()
    private let sophie = UUID()
    private let household = UUID()
    private let today = PlainDay.string(from: .now)
    private var yesterday: String { PlainDay.adding(-1, to: today)! }

    /// Eine Liste mit Punkten im Haushalt: „Gassi“ jeden Tag, gestern fällig.
    private func sharedWalk(server given: FakeSyncBackend? = nil) async throws -> (FakeSyncBackend, Device, Device, TodoTask) {
        let server = given ?? FakeSyncBackend()
        server.addMember(anna, to: household)
        server.addMember(sophie, to: household)
        let a = try Device(backend: server, user: anna)
        let s = try Device(backend: server, user: sophie)
        try await a.sync()
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        let task = TodoTask(listID: list.id, title: "Gassi")
        task.updateSchedule(recurrence: .weekly, weekdays: WeekdayMask.all, intervalDays: 1, points: 3, reminderMinutes: nil, today: yesterday)
        XCTAssertEqual(task.nextDue, yesterday)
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

    func testServerOhneAuslassenWirdErkanntUndSpaeterNachgeholt() async throws {
        let server = FakeSyncBackend()
        server.supportsSkip = false
        let (_, a, _, _) = try await sharedWalk(server: server)
        XCTAssertFalse(a.engine.store.load().skippingAvailable)
        server.supportsSkip = true
        let report = try await a.sync()
        XCTAssertEqual(report.uploaded, 0)
        XCTAssertTrue(a.engine.store.load().skippingAvailable)
    }

    /// Der Hinweis läuft auch ab, wenn ihn gerade keine Seite zeigt.
    func testHinweisLaeuftOhneAnsichtAb() async throws {
        let toast = ChoreUndoToast()
        let first = TaskCompletion(householdID: UUID(), listID: UUID(), taskID: UUID())
        let second = TaskCompletion(householdID: UUID(), listID: UUID(), taskID: UUID())
        toast.show(first, for: .milliseconds(50))
        toast.show(second, for: .milliseconds(400))
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(toast.completion?.id, second.id, "Der ältere Ablauf gilt nicht mehr")
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertNil(toast.completion)
    }

    func testUeberfaelligAuslassenHeuteDranUndHakenGehtNoch() async throws {
        let (server, a, s, task) = try await sharedWalk()
        XCTAssertTrue(a.engine.store.load().skippingAvailable)
        let actions = ChoreActions(backend: FakeChoreBackend(server: server, user: anna, today: today), isSignedIn: { true }) {}

        let skipped = await actions.skip(task, in: a.context)
        XCTAssertTrue(skipped)
        XCTAssertNil(actions.errorMessage)
        let entry = try XCTUnwrap(a.context.fetch(FetchDescriptor<TaskCompletion>()).first)
        XCTAssertTrue(entry.isSkipped)
        XCTAssertEqual(entry.dueOn, yesterday)
        XCTAssertEqual(ChoreUndoToast.shared.completion?.id, entry.id)

        let report = try await a.sync()
        XCTAssertEqual(report.uploaded, 0, "Die Aufgabe darf nicht als lokal geändert hochgehen")
        XCTAssertEqual(task.nextDue, today, "Die Runde von heute ist normal dran")

        // Sophie sieht im Verlauf, dass Anna ausgelassen hat, und kann heute abhaken.
        try await s.sync()
        let seen = try XCTUnwrap(s.context.fetch(FetchDescriptor<TaskCompletion>()).first)
        XCTAssertTrue(seen.isSkipped)
        XCTAssertEqual(seen.userID, anna)
        let sophiesTask = try XCTUnwrap(s.tasks().first)
        let groups = ChoreDayGroups([sophiesTask], in: try XCTUnwrap(s.context.fetch(FetchDescriptor<TodoList>()).first),
                                    completions: [seen], today: today)
        XCTAssertEqual(groups.due.count, 1)
        let sophieActions = ChoreActions(backend: FakeChoreBackend(server: server, user: sophie, today: today), isSignedIn: { true }) {}
        let done = await sophieActions.complete(sophiesTask, in: s.context)
        XCTAssertTrue(done, sophieActions.errorMessage ?? "")
        try await s.sync()
        XCTAssertEqual(sophiesTask.nextDue, PlainDay.adding(1, to: today))
    }

    func testHeuteAuslassenNaechsterPlantagUndZuruecknehmen() async throws {
        let (server, a, _, task) = try await sharedWalk()
        let actions = ChoreActions(backend: FakeChoreBackend(server: server, user: anna, today: today), isSignedIn: { true }) {}
        let first = await actions.skip(task, in: a.context)
        XCTAssertTrue(first)
        try await a.sync()
        XCTAssertEqual(task.nextDue, today)
        let second = await actions.skip(task, in: a.context)
        XCTAssertTrue(second)
        try await a.sync()
        XCTAssertEqual(task.nextDue, PlainDay.adding(1, to: today))

        // Zurücknehmen in umgekehrter Reihenfolge stellt die Fälligkeiten wieder her.
        let entries = try a.context.fetch(FetchDescriptor<TaskCompletion>(sortBy: [SortDescriptor(\.dueOn, order: .reverse)]))
        XCTAssertEqual(entries.map(\.dueOn), [today, yesterday])
        let undoneToday = await actions.undo(entries[0], in: a.context)
        XCTAssertTrue(undoneToday)
        try await a.sync()
        XCTAssertEqual(task.nextDue, today)
        let undoneYesterday = await actions.undo(try XCTUnwrap(a.context.fetch(FetchDescriptor<TaskCompletion>()).first), in: a.context)
        XCTAssertTrue(undoneYesterday)
        try await a.sync()
        XCTAssertEqual(task.nextDue, yesterday)
        XCTAssertTrue(try a.context.fetch(FetchDescriptor<TaskCompletion>()).isEmpty)
    }

    func testNochNichtFaelligeRundeWirdNichtGesendet() async throws {
        let (server, a, _, task) = try await sharedWalk()
        let backend = FakeChoreBackend(server: server, user: anna, today: today)
        let actions = ChoreActions(backend: backend, isSignedIn: { true }) {}
        let done = await actions.complete(task, in: a.context)
        XCTAssertTrue(done)
        try await a.sync()
        let calls = backend.calls
        let skipped = await actions.skip(task, in: a.context)
        XCTAssertFalse(skipped)
        XCTAssertEqual(backend.calls, calls)
        XCTAssertNotNil(actions.errorMessage)
    }

    func testGleichzeitigAbgehaktDannAuslassenAbgelehnt() async throws {
        let (server, a, s, task) = try await sharedWalk()
        let annaActions = ChoreActions(backend: FakeChoreBackend(server: server, user: anna, today: today), isSignedIn: { true }) {}
        let sophieActions = ChoreActions(backend: FakeChoreBackend(server: server, user: sophie, today: today), isSignedIn: { true }) {}
        let done = await annaActions.complete(task, in: a.context)
        XCTAssertTrue(done)
        let skipped = await sophieActions.skip(try XCTUnwrap(s.tasks().first), in: s.context)
        XCTAssertFalse(skipped)
        XCTAssertEqual(sophieActions.errorMessage, "Das ist für diese Runde schon erledigt.")
        XCTAssertEqual(server.completionRows.count, 1)
    }
}
#endif
