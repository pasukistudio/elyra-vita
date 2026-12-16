#if DEBUG
import SwiftData
import XCTest
@testable import Elyra_Vita

/// Aufgaben mit Punkten auf der Uhr: Stand, Fälligkeit und Abhaken über das iPhone.
@MainActor
final class WatchChoreTests: XCTestCase {
    private let anna = UUID()
    private let sophie = UUID()
    private let household = UUID()
    private let today = PlainDay.string(from: .now)

    // MARK: Stand für die Uhr

    func testStateCarriesChoresSeparatelyWithDueOnesFirst() throws {
        let context = ModelContext(try TestStore.inMemory())
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        context.insert(list)
        let today = "2026-12-16"
        func chore(_ title: String, due: String, recurrence: TodoRecurrence = .interval, interval: Int = 7) -> TodoTask {
            let task = TodoTask(listID: list.id, title: title)
            task.updateSchedule(recurrence: recurrence, weekday: 3, intervalDays: interval, points: 2,
                                reminderMinutes: nil, today: today)
            task.nextDue = due
            context.insert(task)
            return task
        }
        let later = chore("Fenster", due: "2026-12-20")
        let overdue = chore("Bad", due: "2026-12-14")
        let todays = chore("Müll", due: today, interval: 2)
        let done = chore("Wäsche", due: today)
        let plain = TodoTask(listID: list.id, title: "Geschenk kaufen")
        context.insert(plain)
        let completion = TaskCompletion(householdID: household, listID: list.id, taskID: done.id)
        completion.dueOn = today
        context.insert(completion)
        try context.save()

        let now = try XCTUnwrap(PlainDay.date(from: today))
        let group = try XCTUnwrap(WatchListIntake.state(in: context, now: now).todos.first)
        XCTAssertEqual(group.items.map(\.title), ["Geschenk kaufen"], "Aufgaben mit Punkten nicht als gewöhnliche Einträge")
        let chores = try XCTUnwrap(group.chores)
        XCTAssertEqual(chores.map(\.title), ["Bad", "Müll", "Fenster", "Wäsche"])
        XCTAssertEqual(chores.map(\.id), [overdue.id, todays.id, later.id, done.id])
        XCTAssertEqual(chores.last?.isDone, true)
        XCTAssertEqual(chores.first?.points, 2)
        // Einen Tag früher geht, außer im Abstand von ein, zwei Tagen.
        XCTAssertEqual(chores.first { $0.id == later.id }?.earliest, "2026-12-19")
        XCTAssertEqual(chores.first { $0.id == todays.id }?.earliest, today)
    }

    func testListWithoutChoresSendsNoChoreField() throws {
        let context = ModelContext(try TestStore.inMemory())
        let list = TodoList(name: "Privat")
        context.insert(list)
        context.insert(TodoTask(listID: list.id, title: "Anrufen"))
        try context.save()
        XCTAssertNil(WatchListIntake.state(in: context).todos.first?.chores)
    }

    func testOldToggleForAChoreIsStillRejected() throws {
        let context = ModelContext(try TestStore.inMemory())
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        let task = TodoTask(listID: list.id, title: "Müll")
        task.updateSchedule(recurrence: .interval, weekday: nil, intervalDays: 3, points: 1, reminderMinutes: nil, today: today)
        context.insert(list)
        context.insert(task)
        try context.save()
        XCTAssertFalse(WatchListIntake.apply(WatchListToggle(kind: .todo, itemID: task.id, isDone: true), in: context))
        XCTAssertFalse(task.isCompleted)
    }

    // MARK: Alte und neue Versionen

    /// So sah die Liste bei einer älteren Uhr aus.
    private struct OldGroup: Codable { var id: UUID; var name: String; var items: [WatchListItem] }

    func testOldAndNewVersionsDecodeEachOther() throws {
        let chore = WatchChoreItem(id: UUID(), title: "Müll", nextDue: "2026-12-16", earliest: "2026-12-16", points: 1, isDone: false)
        let new = WatchListGroup(id: UUID(), name: "Haushalt", items: [], chores: [chore])
        // Eine ältere Uhr liest den neuen Stand und sieht die Aufgaben mit Punkten nicht.
        let old = try JSONDecoder().decode(OldGroup.self, from: JSONEncoder().encode(new))
        XCTAssertEqual(old.items, [])
        // Eine neue Uhr liest den Stand eines älteren iPhones.
        let fromOld = try JSONDecoder().decode(WatchListGroup.self, from: JSONEncoder().encode(OldGroup(id: new.id, name: "Alt", items: [])))
        XCTAssertNil(fromOld.chores)
        // Ein älteres iPhone kennt den Schlüssel nicht und liest keinen Umschalter heraus.
        let info = try WatchListMessage.userInfo(for: WatchChoreRequest(taskID: chore.id, expectedDue: "2026-12-16", doneOn: "2026-12-16"))
        XCTAssertNil(WatchListMessage.request(from: info))
        XCTAssertNotNil(WatchListMessage.choreRequest(from: info))
        XCTAssertNil(WatchListMessage.choreReply(from: ["choreReply": Data("{}".utf8)]))
    }

    // MARK: Fälligkeit auf der Uhr

    func testDueLabels() {
        let today = "2026-12-16" // Mittwoch
        XCTAssertEqual(WatchChoreDay.label(nextDue: today, today: today).text, "Heute")
        XCTAssertEqual(WatchChoreDay.label(nextDue: today, today: today).urgency, .today)
        XCTAssertEqual(WatchChoreDay.label(nextDue: "2026-12-15", today: today).text, "Gestern")
        XCTAssertEqual(WatchChoreDay.label(nextDue: "2026-12-10", today: today).urgency, .overdue)
        XCTAssertEqual(WatchChoreDay.label(nextDue: "2026-12-10", today: today).text, "10. Dez.")
        XCTAssertEqual(WatchChoreDay.label(nextDue: "2026-12-17", today: today).text, "Morgen")
        XCTAssertEqual(WatchChoreDay.label(nextDue: "2026-12-18", today: today).text, "Fr")
        XCTAssertEqual(WatchChoreDay.label(nextDue: "2026-12-18", today: today).urgency, .upcoming)
        XCTAssertEqual(WatchChoreDay.label(nextDue: "2027-01-02", today: today).text, "2. Jan.")
        XCTAssertEqual(WatchChoreDay.phrase("2026-12-17", today: today), "morgen")
        XCTAssertEqual(WatchChoreDay.phrase("2026-12-19", today: today), "Samstag")
        XCTAssertEqual(WatchChoreDay.days(from: "2026-12-31", to: "2027-01-01"), 1)
        XCTAssertTrue(WatchChoreDay.isDue("2026-12-15", today: today))
        XCTAssertFalse(WatchChoreDay.isDue("2026-12-17", today: today))
    }

    func testLateTickExpiresWhenTheServerWouldRejectIt() {
        let request = WatchChoreRequest(taskID: UUID(), expectedDue: "2026-12-14", doneOn: "2026-12-14")
        XCTAssertFalse(request.isExpired(today: "2026-12-16"))
        XCTAssertTrue(request.isExpired(today: "2026-12-17"))
    }

    // MARK: Abhaken über das iPhone

    private func sharedChoreList() async throws -> (FakeSyncBackend, Device, Device, TodoTask) {
        let server = FakeSyncBackend()
        server.addMember(anna, to: household)
        server.addMember(sophie, to: household)
        let a = try Device(backend: server, user: anna)
        let s = try Device(backend: server, user: sophie)
        try await a.sync()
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
        return (server, a, s, try XCTUnwrap(a.tasks().first))
    }

    private func reply(_ intake: WatchChoreIntake, _ request: WatchChoreRequest, in context: ModelContext) async -> [WatchChoreReply] {
        var replies: [WatchChoreReply] = []
        await intake.complete(request, in: context) { replies.append($0) }
        return replies
    }

    func testWatchTickGoesToTheServerWithTheWatchIDAndNeverMovesTheDueDate() async throws {
        let (server, a, _, task) = try await sharedChoreList()
        var refreshed = 0
        let intake = WatchChoreIntake(backend: FakeChoreBackend(server: server, user: anna, today: today),
                                      isSignedIn: { true }) { refreshed += 1 }
        let request = WatchChoreRequest(taskID: task.id, expectedDue: today, doneOn: today)

        let first = await reply(intake, request, in: a.context)
        XCTAssertEqual(first.map(\.outcome), [.done])
        XCTAssertEqual(first.first?.id, request.id)
        XCTAssertEqual(refreshed, 1)
        XCTAssertEqual(task.nextDue, today, "Die Fälligkeit rückt nur mit dem Abgleich vor")
        XCTAssertNotNil(server.completionRows[SyncFormat.key(request.id)])

        // Dieselbe Anfrage noch einmal (doppelt zugestellt): gespeichert, aber nur einmal.
        let second = await reply(intake, request, in: a.context)
        XCTAssertEqual(second.map(\.outcome), [.done])
        XCTAssertEqual(server.completionRows.count, 1)
        XCTAssertEqual(try a.context.fetch(FetchDescriptor<TaskCompletion>()).count, 1)

        // Der Stand für die Uhr zeigt die Runde als erledigt.
        let chores = WatchListIntake.state(in: a.context).todos.first?.chores
        XCTAssertEqual(chores?.first?.isDone, true)
        try await a.sync()
        XCTAssertEqual(task.nextDue, PlainDay.adding(3, to: today))
    }

    func testOfflineIsReportedAndTheRetryKeepsTheID() async throws {
        let (server, a, _, task) = try await sharedChoreList()
        let backend = FakeChoreBackend(server: server, user: anna, today: today)
        backend.offline = true
        let intake = WatchChoreIntake(backend: backend, isSignedIn: { true }) {}
        let request = WatchChoreRequest(taskID: task.id, expectedDue: today, doneOn: today)

        let failedReplies = await reply(intake, request, in: a.context)
        let failed = try XCTUnwrap(failedReplies.first)
        XCTAssertEqual(failed.outcome, .failed)
        XCTAssertTrue(failed.keepsID)
        XCTAssertEqual(failed.message, WatchChoreIntake.offline)
        XCTAssertTrue(server.completionRows.isEmpty)

        backend.offline = false
        let done = await reply(intake, request, in: a.context)
        XCTAssertEqual(done.map(\.outcome), [.done])
        XCTAssertEqual(server.completionRows.count, 1)
    }

    func testAlreadyDoneByOthersIsReportedNotCounted() async throws {
        let (server, a, s, task) = try await sharedChoreList()
        let sophies = WatchChoreIntake(backend: FakeChoreBackend(server: server, user: sophie, today: today), isSignedIn: { true }) {}
        let annas = WatchChoreIntake(backend: FakeChoreBackend(server: server, user: anna, today: today), isSignedIn: { true }) {}
        _ = await reply(sophies, WatchChoreRequest(taskID: task.id, expectedDue: today, doneOn: today), in: s.context)

        let lateReplies = await reply(annas, WatchChoreRequest(taskID: task.id, expectedDue: today, doneOn: today), in: a.context)
        let late = try XCTUnwrap(lateReplies.first)
        XCTAssertEqual(late.outcome, .failed)
        XCTAssertFalse(late.keepsID)
        XCTAssertEqual(late.message, "Das ist für diese Runde schon erledigt.")
        XCTAssertEqual(server.completionRows.count, 1)
    }

    func testTooLateDeliveryIsReported() async throws {
        let (server, a, _, task) = try await sharedChoreList()
        let intake = WatchChoreIntake(backend: FakeChoreBackend(server: server, user: anna, today: today), isSignedIn: { true }) {}
        let old = try XCTUnwrap(PlainDay.adding(-3, to: today))
        let replies = await reply(intake, WatchChoreRequest(taskID: task.id, expectedDue: today, doneOn: old), in: a.context)
        let result = try XCTUnwrap(replies.first)
        XCTAssertEqual(result.outcome, .failed)
        XCTAssertEqual(result.message, WatchChoreIntake.tooLate)
        XCTAssertTrue(server.completionRows.isEmpty)
    }

    func testWithoutAccountNothingGoesToTheServer() async throws {
        let (server, a, _, task) = try await sharedChoreList()
        let backend = FakeChoreBackend(server: server, user: anna, today: today)
        let intake = WatchChoreIntake(backend: backend, isSignedIn: { false }) {}
        let result = await reply(intake, WatchChoreRequest(taskID: task.id, expectedDue: today, doneOn: today), in: a.context)
        XCTAssertEqual(result.map(\.message), [WatchChoreIntake.accountRequired])
        XCTAssertEqual(backend.calls, 0)
    }

    func testConnectorRepliesToTheWatch() async throws {
        let (server, a, _, task) = try await sharedChoreList()
        let transport = FakeWatchTransport()
        let connector = WatchConnector(
            transport: transport,
            health: WeightHealthWriter(store: nil),
            waterHealth: WaterHealthWriter(store: nil),
            chores: WatchChoreIntake(backend: FakeChoreBackend(server: server, user: anna, today: today), isSignedIn: { true }) {},
            pendingDefaults: UserDefaults(suiteName: "WatchChoreTests-\(UUID().uuidString)") ?? .standard
        )
        connector.attach(context: a.context)
        let request = WatchChoreRequest(taskID: task.id, expectedDue: today, doneOn: today)
        await connector.process(request)
        let replies = transport.replies.compactMap(WatchListMessage.choreReply(from:))
        XCTAssertEqual(replies.map(\.outcome), [.done])
        XCTAssertEqual(replies.first?.id, request.id)
        // Der Stand an die Uhr zeigt den Haken.
        let state = transport.contexts.last.flatMap(WatchListMessage.state(from:))
        XCTAssertEqual(state?.todos.first?.chores?.first?.isDone, true)
    }
}

/// Name im Haushalt: nur senden, wenn er sich geändert hat oder nie ankam.
@MainActor
final class OwnNameUploadTests: XCTestCase {
    func testSendsOnlyChangedNames() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "OwnNameUploadTests-\(UUID().uuidString)"))
        let upload = OwnNameUpload(defaults: defaults)
        let me = UUID(), other = UUID()
        XCTAssertNil(upload.nameToSend("  ", user: me))
        XCTAssertEqual(upload.nameToSend(" Anna ", user: me), "Anna")
        upload.markSent("Anna", user: me)
        XCTAssertNil(upload.nameToSend("Anna", user: me))
        XCTAssertEqual(upload.nameToSend("Anna B.", user: me), "Anna B.")
        // Ein anderes Konto auf demselben Gerät sendet seinen Namen selbst.
        XCTAssertEqual(upload.nameToSend("Anna", user: other), "Anna")
        XCTAssertEqual(upload.nameToSend(String(repeating: "x", count: 200), user: me)?.count, OwnNameUpload.maxLength)
    }

    func testHouseholdsReloadIsThrottled() {
        let now = Date()
        XCTAssertTrue(HouseholdService.isReloadDue(lastLoadedAt: nil, now: now, force: false))
        XCTAssertFalse(HouseholdService.isReloadDue(lastLoadedAt: now.addingTimeInterval(-45), now: now, force: false))
        XCTAssertTrue(HouseholdService.isReloadDue(lastLoadedAt: now.addingTimeInterval(-45), now: now, force: true))
        XCTAssertTrue(HouseholdService.isReloadDue(lastLoadedAt: now.addingTimeInterval(-HouseholdService.refreshInterval), now: now, force: false))
    }

    func testMemberNamesFallBackToMitglied() {
        let me = UUID(), anna = UUID(), ben = UUID(), home = UUID()
        let result = HouseholdService.households(
            rows: [(home, "Zuhause")],
            members: [(home, me, "owner"), (home, anna, "member"), (home, ben, "member")],
            names: [anna: "Anna", ben: ""],
            me: me
        )
        XCTAssertEqual(result.first?.members.map(\.name), ["Du", "Anna", "Mitglied"])
    }
}
#endif
