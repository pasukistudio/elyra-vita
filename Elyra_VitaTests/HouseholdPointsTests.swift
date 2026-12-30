#if DEBUG
import Supabase
import SwiftData
import XCTest
@testable import Elyra_Vita

// MARK: - Nachgebildete Funktionen complete_task / undo_completion

/// Verhält sich wie die beiden Funktionen der Datenbank auf dem nachgebildeten Server.
@MainActor
final class FakeChoreBackend: ChoreBackend {
    struct ServerError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    let server: FakeSyncBackend
    let user: UUID
    var today: String
    /// Zeit des Servers für `created_at` bei „bei Bedarf“.
    var now: Date = .now
    var offline = false
    /// Hält `complete` so lange an, etwa für einen Doppeltipp während des Versuchs.
    var delay: Duration?
    private(set) var calls = 0

    init(server: FakeSyncBackend, user: UUID, today: String) {
        self.server = server
        self.user = user
        self.today = today
    }

    func complete(id: UUID, task: UUID, expectedDue: String, doneOn: String) async throws -> SyncRow {
        calls += 1
        if let delay { try await Task.sleep(for: delay) }
        if offline { throw URLError(.notConnectedToInternet) }
        let key = SyncFormat.key(id)
        if let existing = server.completionRows[key] {
            guard existing.uuid("task_id") == task, existing.uuid("user_id") == user,
                  existing.bool("skipped") != true else {
                throw ServerError(message: "completion id already used")
            }
            if existing.isDeleted { throw ServerError(message: "completion was undone") }
            return existing
        }
        let taskKey = SyncFormat.key(task)
        guard let row = server.tables[.todoTasks]?[taskKey], !row.isDeleted,
              let household = row.uuid("household_id"), server.isMember(user, of: household) else {
            throw ServerError(message: "task not found")
        }
        let recurrence = TodoRecurrence(rawValue: row.string("recurrence") ?? "none") ?? .none
        let list = row.string("list_id").flatMap { server.tables[.todoLists]?[$0] }
        guard recurrence != .none, list?.bool("counts_points") == true else {
            throw ServerError(message: "task does not count points")
        }
        guard let lower = PlainDay.adding(-2, to: today), let upper = PlainDay.adding(1, to: today),
              doneOn >= lower, doneOn <= upper else { throw ServerError(message: "date out of range") }
        let all = server.completionRows.values.filter { $0.uuid("task_id") == task && !$0.isDeleted }
        // Wie `complete_task`: Ausgelassene Runden zählen bei „ein Haken je Tag“ nicht.
        let mine = all.filter { $0.bool("skipped") != true }
        if recurrence == .once {
            // Wie `complete_task` bei „einmalig“: ein Haken, danach erledigt.
            guard let start = row.string("next_due"), start == expectedDue else {
                throw ServerError(message: "schedule changed")
            }
            if row.bool("is_completed") == true || mine.contains(where: { $0.string("due_on") == start }) {
                throw ServerError(message: "already done")
            }
            let completion: SyncRow = [
                "id": .string(key), "household_id": .string(SyncFormat.key(household)),
                "list_id": row["list_id"] ?? .null, "task_id": .string(taskKey), "user_id": .string(SyncFormat.key(user)),
                "title": row["title"] ?? .string(""), "points": row["points"] ?? .int(1),
                "due_on": .string(start), "done_on": .string(doneOn), "next_due_set": .string(start),
                "skipped": .bool(false),
                "created_at": SyncFormat.timestamp(now), "change_seq": .int(server.nextSeq(household)), "deleted_at": .null,
            ]
            server.completionRows[key] = completion
            var updated = row
            updated["is_completed"] = .bool(true)
            updated["completed_at"] = SyncFormat.timestamp(now)
            updated["change_seq"] = .int(server.nextSeq(household))
            server.tables[.todoTasks]?[taskKey] = updated
            return completion
        }
        if recurrence == .onDemand {
            // Wie `complete_task` bei „bei Bedarf“: ohne Abstand, jeder Haken zählt.
            guard let start = row.string("next_due"), start == expectedDue else {
                throw ServerError(message: "schedule changed")
            }
            if doneOn < start { throw ServerError(message: "not due yet") }
            let completion: SyncRow = [
                "id": .string(key), "household_id": .string(SyncFormat.key(household)),
                "list_id": row["list_id"] ?? .null, "task_id": .string(taskKey), "user_id": .string(SyncFormat.key(user)),
                "title": row["title"] ?? .string(""), "points": row["points"] ?? .int(1),
                "due_on": .string(doneOn), "done_on": .string(doneOn), "next_due_set": .string(start),
                "on_demand": .bool(true), "skipped": .bool(false),
                "created_at": SyncFormat.timestamp(now), "change_seq": .int(server.nextSeq(household)), "deleted_at": .null,
            ]
            server.completionRows[key] = completion
            return completion
        }
        if recurrence.isCount {
            // Wie `complete_task` bei x-mal pro Woche/Monat: Zeitraum von done_on.
            guard let start = ChorePeriod.start(of: doneOn, recurrence: recurrence),
                  let end = ChorePeriod.end(of: doneOn, recurrence: recurrence),
                  expectedDue >= start, expectedDue <= end else { throw ServerError(message: "schedule changed") }
            if let planStart = row.string("next_due"), doneOn < planStart { throw ServerError(message: "not due yet") }
            if mine.contains(where: { $0.string("done_on") == doneOn || $0.string("due_on") == doneOn }) {
                throw ServerError(message: "already done")
            }
            let done = mine.filter { ($0.string("done_on") ?? "") >= start && ($0.string("done_on") ?? "") <= end }.count
            if done >= row.int("times_per_period") ?? 1 { throw ServerError(message: "already done") }
            let completion: SyncRow = [
                "id": .string(key), "household_id": .string(SyncFormat.key(household)),
                "list_id": row["list_id"] ?? .null, "task_id": .string(taskKey), "user_id": .string(SyncFormat.key(user)),
                "title": row["title"] ?? .string(""), "points": row["points"] ?? .int(1),
                "due_on": .string(doneOn), "done_on": .string(doneOn), "next_due_set": row["next_due"] ?? .null,
                "created_at": SyncFormat.timestamp(.now), "change_seq": .int(server.nextSeq(household)), "deleted_at": .null,
            ]
            server.completionRows[key] = completion
            return completion
        }
        if all.contains(where: { $0.string("due_on") == expectedDue }) || mine.contains(where: { $0.string("done_on") == doneOn }) {
            throw ServerError(message: "already done")
        }
        guard let due = row.string("next_due"), due == expectedDue else { throw ServerError(message: "schedule changed") }
        let interval = row.int("interval_days") ?? 1
        let weekdays = recurrence == .weekly ? row.int("weekdays") ?? row.int("weekday").map(WeekdayMask.bit) ?? 0 : 0
        guard TodoRecurrenceRules.canComplete(
            recurrence: recurrence, intervalDays: interval, weekdays: weekdays, nextDue: due, today: doneOn
        ) else {
            throw ServerError(message: "not due yet")
        }
        let following = TodoRecurrenceRules.following(
            recurrence: recurrence, intervalDays: interval, weekdays: weekdays, nextDue: due, doneOn: doneOn
        ) ?? due
        let completion: SyncRow = [
            "id": .string(key), "household_id": .string(SyncFormat.key(household)),
            "list_id": row["list_id"] ?? .null, "task_id": .string(taskKey), "user_id": .string(SyncFormat.key(user)),
            "title": row["title"] ?? .string(""), "points": row["points"] ?? .int(1),
            "due_on": .string(expectedDue), "done_on": .string(doneOn), "next_due_set": .string(following),
            "created_at": SyncFormat.timestamp(.now), "change_seq": .int(server.nextSeq(household)), "deleted_at": .null,
        ]
        server.completionRows[key] = completion
        var updated = row
        updated["next_due"] = .string(following)
        updated["change_seq"] = .int(server.nextSeq(household))
        server.tables[.todoTasks]?[taskKey] = updated
        return completion
    }

    /// Wie `skip_task`.
    func skip(id: UUID, task: UUID, expectedDue: String, doneOn: String) async throws -> SyncRow {
        calls += 1
        if offline { throw URLError(.notConnectedToInternet) }
        let key = SyncFormat.key(id)
        if let existing = server.completionRows[key] {
            guard existing.uuid("task_id") == task, existing.uuid("user_id") == user,
                  existing.bool("skipped") == true else {
                throw ServerError(message: "completion id already used")
            }
            if existing.isDeleted { throw ServerError(message: "completion was undone") }
            return existing
        }
        let taskKey = SyncFormat.key(task)
        guard let row = server.tables[.todoTasks]?[taskKey], !row.isDeleted,
              let household = row.uuid("household_id"), server.isMember(user, of: household) else {
            throw ServerError(message: "task not found")
        }
        let recurrence = TodoRecurrence(rawValue: row.string("recurrence") ?? "none") ?? .none
        let list = row.string("list_id").flatMap { server.tables[.todoLists]?[$0] }
        guard recurrence != .none, list?.bool("counts_points") == true else {
            throw ServerError(message: "task does not count points")
        }
        guard recurrence == .weekly || recurrence == .interval else { throw ServerError(message: "task cannot be skipped") }
        guard let lower = PlainDay.adding(-2, to: today), let upper = PlainDay.adding(1, to: today),
              doneOn >= lower, doneOn <= upper else { throw ServerError(message: "date out of range") }
        if server.completionRows.values.contains(where: {
            $0.uuid("task_id") == task && !$0.isDeleted && $0.string("due_on") == expectedDue
        }) {
            throw ServerError(message: "already done")
        }
        guard let due = row.string("next_due"), due == expectedDue else { throw ServerError(message: "schedule changed") }
        guard due <= doneOn else { throw ServerError(message: "not due yet") }
        let weekdays = recurrence == .weekly ? row.int("weekdays") ?? row.int("weekday").map(WeekdayMask.bit) ?? 0 : 0
        let following = TodoRecurrenceRules.afterSkip(
            recurrence: recurrence, intervalDays: row.int("interval_days") ?? 1, weekdays: weekdays, nextDue: due,
            today: doneOn
        ) ?? due
        let completion: SyncRow = [
            "id": .string(key), "household_id": .string(SyncFormat.key(household)),
            "list_id": row["list_id"] ?? .null, "task_id": .string(taskKey), "user_id": .string(SyncFormat.key(user)),
            "title": row["title"] ?? .string(""), "points": .int(0), "skipped": .bool(true),
            "due_on": .string(expectedDue), "done_on": .string(doneOn), "next_due_set": .string(following),
            "created_at": SyncFormat.timestamp(.now), "change_seq": .int(server.nextSeq(household)), "deleted_at": .null,
        ]
        server.completionRows[key] = completion
        var updated = row
        updated["next_due"] = .string(following)
        updated["change_seq"] = .int(server.nextSeq(household))
        server.tables[.todoTasks]?[taskKey] = updated
        return completion
    }

    func undo(id: UUID) async throws {
        calls += 1
        if offline { throw URLError(.notConnectedToInternet) }
        let key = SyncFormat.key(id)
        guard var completion = server.completionRows[key], completion.uuid("user_id") == user,
              let household = completion.uuid("household_id") else { throw ServerError(message: "completion not found") }
        guard !completion.isDeleted else { return }
        completion["deleted_at"] = SyncFormat.timestamp(.now)
        completion["change_seq"] = .int(server.nextSeq(household))
        server.completionRows[key] = completion
        // Wie `undo_completion`: nur Haken, die die Fälligkeit verschoben haben.
        if let taskKey = completion.string("task_id"), var task = server.tables[.todoTasks]?[taskKey],
           task["next_due"] == completion["next_due_set"],
           completion.bool("skipped") == true
           || (completion.string("next_due_set") ?? "") > (completion.string("done_on") ?? ""),
           !(TodoRecurrence(rawValue: task.string("recurrence") ?? "none")?.isCount ?? false) {
            task["next_due"] = completion["due_on"]
            task["change_seq"] = .int(server.nextSeq(household))
            server.tables[.todoTasks]?[taskKey] = task
        }
        // Wie `undo_completion` bei „einmalig“: wieder offen.
        if let taskKey = completion.string("task_id"), var task = server.tables[.todoTasks]?[taskKey],
           task.string("recurrence") == "once", task.bool("is_completed") == true,
           task["next_due"] == completion["due_on"], completion.bool("skipped") != true {
            task["is_completed"] = .bool(false)
            task["completed_at"] = .null
            task["change_seq"] = .int(server.nextSeq(household))
            server.tables[.todoTasks]?[taskKey] = task
        }
    }
}

// MARK: - Abgleich

@MainActor
final class HouseholdPointsSyncTests: XCTestCase {
    private let anna = UUID()
    private let sophie = UUID()
    private let household = UUID()
    private let today = PlainDay.string(from: .now)

    /// Persönliche Liste mit zwei Aufgaben, auf zwei Geräten desselben Kontos.
    private func twoDevicesWithLegacyState() async throws -> (FakeSyncBackend, Device, Device) {
        let server = FakeSyncBackend()
        server.supportsPoints = false
        let a = try Device(backend: server, user: anna)
        let b = try Device(backend: server, user: anna)
        let list = TodoList(name: "Haushalt")
        a.context.insert(list)
        a.context.insert(TodoTask(listID: list.id, title: "Wäsche", note: "60 Grad", priority: 2))
        a.context.insert(TodoTask(listID: list.id, title: "Bad"))
        try a.context.save()
        try await a.sync()
        try await b.sync()
        return (server, a, b)
    }

    private func state(of device: Device) -> SyncState {
        device.engine.store.load()
    }

    func testWithoutServerSupportNoPointsColumnsAreSentAndFormatStaysOld() async throws {
        let (server, a, b) = try await twoDevicesWithLegacyState()
        XCTAssertEqual(state(of: a).format, 0)
        XCTAssertEqual(server.liveIDs(.todoTasks).count, 2)
        XCTAssertEqual(try b.tasks().count, 2)
        let again = try await a.sync()
        XCTAssertEqual(again, SyncReport())
    }

    /// Der kritische Fall nach dem Update: Die alten Fingerabdrücke kennen die
    /// neuen Spalten nicht. Ohne Umstieg gälten alle Aufgaben als geändert und
    /// würden die Wiederholung vom anderen Gerät mit "none" überschreiben.
    func testUpgradeKeepsExistingTasksUnchangedAndTakesServerRecurrence() async throws {
        let (server, a, b) = try await twoDevicesWithLegacyState()
        server.supportsPoints = true

        // B ist schon umgestiegen und macht "Wäsche" wiederkehrend.
        let first = try await b.sync()
        XCTAssertEqual(first.uploaded, 0, "Beim Umstieg darf nichts hochgehen")
        XCTAssertEqual(state(of: b).format, SyncState.currentFormat)
        let washing = try XCTUnwrap(b.tasks().first { $0.title == "Wäsche" })
        washing.updateSchedule(recurrence: .weekly, weekday: 6, intervalDays: 1, points: 3, reminderMinutes: 540, today: today)
        try b.context.save()
        let value1 = try await b.sync().uploaded
        XCTAssertEqual(value1, 1)

        // A steigt jetzt um: lädt nichts hoch und übernimmt die Wiederholung.
        let report = try await a.sync()
        XCTAssertEqual(report.uploaded, 0)
        XCTAssertEqual(state(of: a).format, SyncState.currentFormat)
        let mine = try XCTUnwrap(a.tasks().first { $0.title == "Wäsche" })
        XCTAssertEqual(mine.recurrence, .weekly)
        XCTAssertEqual(mine.weekday, 6)
        XCTAssertEqual(mine.points, 3)
        XCTAssertEqual(mine.reminderMinutes, 540)
        XCTAssertEqual(mine.note, "60 Grad")
        let serverRow = try XCTUnwrap(server.tables[.todoTasks]?[SyncFormat.key(mine.id)])
        XCTAssertEqual(serverRow.string("recurrence"), "weekly")
        let value2 = try await a.sync()
        XCTAssertEqual(value2, SyncReport())
    }

    /// Hier vor dem Update geändert, noch nicht hochgeladen: Die Änderung geht
    /// hoch, die Wiederholung vom Server bleibt.
    func testPendingEditFromBeforeTheUpgradeKeepsServerRecurrence() async throws {
        let (server, a, b) = try await twoDevicesWithLegacyState()
        try XCTUnwrap(a.tasks().first { $0.title == "Wäsche" }).update(title: "Wäsche waschen")
        try a.context.save()

        server.supportsPoints = true
        try await b.sync()
        try XCTUnwrap(b.tasks().first { $0.title == "Wäsche" })
            .updateSchedule(recurrence: .interval, weekday: nil, intervalDays: 4, points: 2, reminderMinutes: nil, today: today)
        try b.context.save()
        try await b.sync()

        let report = try await a.sync()
        XCTAssertEqual(report.uploaded, 1)
        let mine = try XCTUnwrap(a.tasks().first { $0.title == "Wäsche waschen" })
        XCTAssertEqual(mine.recurrence, .interval)
        XCTAssertEqual(mine.intervalDays, 4)
        let row = try XCTUnwrap(server.tables[.todoTasks]?[SyncFormat.key(mine.id)])
        XCTAssertEqual(row.string("title"), "Wäsche waschen")
        XCTAssertEqual(row.string("recurrence"), "interval")
        XCTAssertEqual(row.int("interval_days"), 4)
        XCTAssertTrue(state(of: a).pendingPointsMerge.isEmpty)

        try await b.sync()
        XCTAssertEqual(try b.tasks().first { $0.id == mine.id }?.title, "Wäsche waschen")
        XCTAssertEqual(try b.tasks().first { $0.id == mine.id }?.recurrence, .interval)
    }

    func testInvalidTaskStaysLocalAndDoesNotStopTheSync() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: anna)
        let list = TodoList(name: "Haushalt")
        device.context.insert(list)
        let broken = TodoTask(listID: list.id, title: "Ohne Datum")
        broken.recurrence = .weekly // ohne Wochentag und Fälligkeit
        device.context.insert(broken)
        let tooMany = TodoTask(listID: list.id, title: "Zu viele Punkte")
        tooMany.points = 9
        device.context.insert(tooMany)
        device.context.insert(TodoTask(listID: list.id, title: "Gut"))
        try device.context.save()

        let report = try await device.sync()
        XCTAssertEqual(report.uploaded, 2)
        XCTAssertEqual(server.liveIDs(.todoTasks).count, 1)
        XCTAssertEqual(try device.tasks().count, 3)
    }

    // MARK: Haushalt und Erledigungen

    private func sharedChoreList() async throws -> (FakeSyncBackend, Device, Device, TodoTask) {
        let server = FakeSyncBackend()
        server.addMember(anna, to: household)
        server.addMember(sophie, to: household)
        let a = try Device(backend: server, user: anna)
        let s = try Device(backend: server, user: sophie)
        try await a.sync()
        // Die Liste liegt schon im Haushalt (wie nach `share_list`).
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        let task = TodoTask(listID: list.id, title: "Müll")
        task.updateSchedule(recurrence: .interval, weekday: nil, intervalDays: 3, points: 2, reminderMinutes: nil, today: today)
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
        let mine = try XCTUnwrap(a.tasks().first)
        return (server, a, s, mine)
    }

    func testCompletingAsksTheServerAndNeverMovesTheDueDateItself() async throws {
        let (server, a, s, task) = try await sharedChoreList()
        let backend = FakeChoreBackend(server: server, user: anna, today: today)
        var refreshed = 0
        let actions = ChoreActions(backend: backend, isSignedIn: { true }) { refreshed += 1 }

        let done = await actions.complete(task, in: a.context)
        XCTAssertTrue(done)
        XCTAssertNil(actions.errorMessage)
        XCTAssertEqual(refreshed, 1)
        // Lokal bleibt die Fälligkeit, bis der Abgleich die des Servers bringt.
        XCTAssertEqual(task.nextDue, today)
        XCTAssertEqual(try a.context.fetch(FetchDescriptor<TaskCompletion>()).count, 1)
        let state = ChoreRowState.make(for: task, completions: try a.context.fetch(FetchDescriptor<TaskCompletion>()),
                                       me: anna, isWorking: false)
        XCTAssertTrue(state.isDoneForCurrentDue)
        XCTAssertTrue(state.canUndoLast)

        let report = try await a.sync()
        XCTAssertEqual(report.uploaded, 0, "Die Aufgabe darf nicht als lokal geändert hochgehen")
        XCTAssertEqual(task.nextDue, PlainDay.adding(3, to: today))

        // Sophie sieht, wer abgehakt hat.
        try await s.sync()
        let seen = try s.context.fetch(FetchDescriptor<TaskCompletion>())
        XCTAssertEqual(seen.count, 1)
        XCTAssertEqual(seen.first?.userID, anna)
        XCTAssertEqual(seen.first?.points, 2)
        XCTAssertEqual(try s.tasks().first?.nextDue, PlainDay.adding(3, to: today))
    }

    func testSecondTickOfTheSameRoundIsRejectedInGerman() async throws {
        let (server, a, s, _) = try await sharedChoreList()
        let annaActions = ChoreActions(backend: FakeChoreBackend(server: server, user: anna, today: today), isSignedIn: { true }) {}
        let sophieActions = ChoreActions(backend: FakeChoreBackend(server: server, user: sophie, today: today), isSignedIn: { true }) {}
        let sophiesTask = try XCTUnwrap(s.tasks().first)

        let value3 = await annaActions.complete(try XCTUnwrap(a.tasks().first), in: a.context)
        XCTAssertTrue(value3)
        let value4 = await sophieActions.complete(sophiesTask, in: s.context)
        XCTAssertFalse(value4)
        XCTAssertEqual(sophieActions.errorMessage, "Das ist für diese Runde schon erledigt.")
        XCTAssertEqual(server.completionRows.count, 1)
    }

    func testOfflineTickIsReportedAndRetriedWithTheSameID() async throws {
        let (server, a, _, task) = try await sharedChoreList()
        let backend = FakeChoreBackend(server: server, user: anna, today: today)
        backend.offline = true
        let actions = ChoreActions(backend: backend, isSignedIn: { true }) {}
        let value5 = await actions.complete(task, in: a.context)
        XCTAssertFalse(value5)
        XCTAssertEqual(actions.errorMessage, "Keine Verbindung. Zum Abhaken mit Punkten brauchst du Internet.")
        XCTAssertTrue(try a.context.fetch(FetchDescriptor<TaskCompletion>()).isEmpty)
        XCTAssertEqual(task.nextDue, today)

        backend.offline = false
        let value6 = await actions.complete(task, in: a.context)
        XCTAssertTrue(value6)
        XCTAssertEqual(server.completionRows.count, 1)
    }

    func testUndoRestoresTheDueDateAndRemovesTheCompletionEverywhere() async throws {
        let (server, a, s, task) = try await sharedChoreList()
        let actions = ChoreActions(backend: FakeChoreBackend(server: server, user: anna, today: today), isSignedIn: { true }) {}
        let value7 = await actions.complete(task, in: a.context)
        XCTAssertTrue(value7)
        try await a.sync()
        try await s.sync()
        XCTAssertEqual(try s.context.fetch(FetchDescriptor<TaskCompletion>()).count, 1)

        let completion = try XCTUnwrap(a.context.fetch(FetchDescriptor<TaskCompletion>()).first)
        let value8 = await actions.undo(completion, in: a.context)
        XCTAssertTrue(value8)
        XCTAssertTrue(try a.context.fetch(FetchDescriptor<TaskCompletion>()).isEmpty)
        try await a.sync()
        XCTAssertEqual(task.nextDue, today)
        try await s.sync()
        XCTAssertTrue(try s.context.fetch(FetchDescriptor<TaskCompletion>()).isEmpty)
    }

    func testStaleUploadCannotTurnTheDueDateBack() async throws {
        let (server, a, s, task) = try await sharedChoreList()
        let actions = ChoreActions(backend: FakeChoreBackend(server: server, user: anna, today: today), isSignedIn: { true }) {}
        let value9 = await actions.complete(task, in: a.context)
        XCTAssertTrue(value9)

        // Sophie hat noch den alten Stand und ändert den Titel.
        try XCTUnwrap(s.tasks().first).update(title: "Müll runterbringen")
        try s.context.save()
        try await s.sync()
        try await s.sync()
        let sophiesTask = try XCTUnwrap(s.tasks().first)
        XCTAssertEqual(sophiesTask.title, "Müll runterbringen")
        XCTAssertEqual(sophiesTask.nextDue, PlainDay.adding(3, to: today))
    }

    func testCompletionsLoadOnceFromZeroAndGoWhenLeaving() async throws {
        let (server, a, _, task) = try await sharedChoreList()
        let actions = ChoreActions(backend: FakeChoreBackend(server: server, user: anna, today: today), isSignedIn: { true }) {}
        let value10 = await actions.complete(task, in: a.context)
        XCTAssertTrue(value10)

        // Ein neues Gerät von Sophie: Die Erledigung kommt mit dem ersten Abgleich.
        let fresh = try Device(backend: server, user: sophie)
        try await fresh.sync()
        XCTAssertEqual(try fresh.context.fetch(FetchDescriptor<TaskCompletion>()).count, 1)
        XCTAssertEqual(fresh.engine.store.load().completionCursors[SyncFormat.key(household)], server.counters[household])

        server.removeMember(sophie, from: household)
        try await fresh.sync()
        XCTAssertTrue(try fresh.context.fetch(FetchDescriptor<TaskCompletion>()).isEmpty)
        XCTAssertNil(fresh.engine.store.load().completionCursors[SyncFormat.key(household)])
        XCTAssertTrue(try fresh.tasks().isEmpty)
    }

    func testWithoutAccountNothingIsSentToTheServer() async throws {
        let (server, a, _, task) = try await sharedChoreList()
        let backend = FakeChoreBackend(server: server, user: anna, today: today)
        let actions = ChoreActions(backend: backend, isSignedIn: { false }) {}
        let done = await actions.complete(task, in: a.context)
        XCTAssertFalse(done)
        XCTAssertEqual(backend.calls, 0)
        XCTAssertNotNil(actions.errorMessage)
    }

    func testSignOutRemovalTakesCompletionsAlong() async throws {
        let (server, a, _, task) = try await sharedChoreList()
        let actions = ChoreActions(backend: FakeChoreBackend(server: server, user: anna, today: today), isSignedIn: { true }) {}
        let value11 = await actions.complete(task, in: a.context)
        XCTAssertTrue(value11)
        try SyncLocalStore.removeLists(except: [], in: a.context)
        XCTAssertTrue(try a.context.fetch(FetchDescriptor<TaskCompletion>()).isEmpty)
    }

    func testCompletionsComeBackAfterSigningOutAndIn() async throws {
        let (server, a, _, task) = try await sharedChoreList()
        let actions = ChoreActions(backend: FakeChoreBackend(server: server, user: anna, today: today), isSignedIn: { true }) {}
        let isDone = await actions.complete(task, in: a.context)
        XCTAssertTrue(isDone)
        try await a.sync()
        for keeping in [true, false] {
            try a.signOut(keepingData: keeping)
            XCTAssertTrue(try a.context.fetch(FetchDescriptor<TaskCompletion>()).isEmpty)
            try await a.sync()
            XCTAssertEqual(try a.context.fetch(FetchDescriptor<TaskCompletion>()).count, 1)
        }
    }

    func testRecurringTaskTravelsWithAllFields() async throws {
        let (_, a, s, task) = try await sharedChoreList()
        task.updateSchedule(recurrence: .weekly, weekday: 6, intervalDays: 3, points: 5, reminderMinutes: 1439, today: today)
        try a.context.save()
        let value12 = try await a.sync().uploaded
        XCTAssertEqual(value12, 1)
        try await s.sync()
        let copy = try XCTUnwrap(s.tasks().first)
        XCTAssertEqual(copy.recurrence, .weekly)
        XCTAssertEqual(copy.weekday, 6)
        XCTAssertEqual(copy.points, 5)
        XCTAssertEqual(copy.reminderMinutes, 1439)
        XCTAssertEqual(copy.nextDue, task.nextDue)
        XCTAssertEqual(try s.context.fetch(FetchDescriptor<TodoList>()).first?.countsPoints, true)
        let value13 = try await s.sync().uploaded
        XCTAssertEqual(value13, 0)
    }
}

extension SyncLocalStore {
    /// Die Zeile eines Modells, ohne es in einen Speicher zu legen.
    @MainActor
    static func rowsInMemory(_ model: any PersistentModel) throws -> SyncRow? {
        let container = try TestStore.inMemory()
        let context = ModelContext(container)
        switch model {
        case let list as TodoList:
            let copy = TodoList(name: list.name)
            copy.id = list.id
            copy.countsPoints = list.countsPoints
            context.insert(copy)
            return try rows(of: .todoLists, in: context)[SyncFormat.key(list.id)]
        case let task as TodoTask:
            let copy = TodoTask(listID: task.listID, title: task.title)
            copy.id = task.id
            copy.recurrenceRawValue = task.recurrenceRawValue
            copy.intervalDays = task.intervalDays
            copy.weekday = task.weekday
            copy.weekdaysMask = task.weekdaysMask
            copy.points = task.points
            copy.nextDue = task.nextDue
            copy.reminderMinutes = task.reminderMinutes
            copy.dueDate = task.dueDate
            copy.isCompleted = task.isCompleted
            copy.completedAt = task.completedAt
            context.insert(copy)
            return try rows(of: .todoTasks, in: context)[SyncFormat.key(task.id)]
        default:
            return nil
        }
    }
}
#endif
