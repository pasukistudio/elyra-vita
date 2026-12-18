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
        XCTAssertEqual(PlainDay.days(from: "2026-12-31", to: "2027-01-01"), 1)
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
/// Wartezeilen der Uhr: Sie enden durch Antwort, neuen Stand oder Meldung,
/// nie gar nicht. Die Antwort des iPhones kommt per `transferUserInfo` und kann
/// ausbleiben (im Simulator kommt sie nie an); der Stand kommt zuverlässig.
final class WatchChoreWaitingTests: XCTestCase {
    private let today = "2026-12-16"
    private let task = UUID()

    private func onDemand(ticks: [WatchChoreTick]?) -> WatchChoreItem {
        WatchChoreItem(id: task, title: "Spülmaschine", nextDue: WatchChoreItem.onDemandDue, earliest: today, points: 1,
                       isDone: false, onDemand: true, todayTicks: ticks)
    }

    private func tick(_ id: UUID, mine: Bool = true) -> WatchChoreTick {
        WatchChoreTick(id: id, at: Date(timeIntervalSince1970: 1_797_400_000), name: mine ? "Du" : "Anna",
                       points: 1, canUndo: mine)
    }

    private func waitingTick() -> (WatchChoreWaiting, UUID) {
        let request = WatchChoreRequest(taskID: task, expectedDue: WatchChoreItem.onDemandDue, doneOn: today)
        var waiting = WatchChoreWaiting()
        waiting.chores = [PendingChore(request: request, title: "Spülmaschine", sentAt: .now)]
        return (waiting, request.id)
    }

    /// Die Ursache: Bei Bedarf ändert sich die Fälligkeit nie, also beendete
    /// nur die Antwort das Warten. Zeigt der Stand den Haken (seine ID ist die
    /// ID der Erledigung), ist er gespeichert, auch ohne Antwort.
    func testOnDemandTickShownByTheStateEndsTheWaiting() {
        var (waiting, id) = waitingTick()
        waiting.apply(chores: [onDemand(ticks: [tick(id)])], today: today)
        XCTAssertTrue(waiting.chores.isEmpty, "der Stand zeigt den Haken: nicht mehr warten")
        XCTAssertNil(waiting.confirmedTicks[task], "zählt einmal, über den Stand")
    }

    func testOnDemandKeepsWaitingWhileTheStateDoesNotShowTheTick() {
        var (waiting, _) = waitingTick()
        waiting.apply(chores: [onDemand(ticks: [tick(UUID(), mine: false)])], today: today)
        XCTAssertEqual(waiting.chores.count, 1, "älterer Stand: weiter warten (und neu senden)")
        waiting.apply(chores: [onDemand(ticks: nil)], today: today)
        XCTAssertEqual(waiting.chores.count, 1, "ein älteres iPhone schickt keine Haken: weiter warten")
    }

    func testUndoEndsWhenTheStateNoLongerShowsTheTick() {
        let id = UUID()
        var waiting = WatchChoreWaiting()
        waiting.undos = [PendingChoreUndo(undo: WatchChoreUndo(id: id, taskID: task), title: "Spülmaschine", sentAt: .now)]
        waiting.apply(chores: [onDemand(ticks: [tick(id)])], today: today)
        XCTAssertEqual(waiting.undos.count, 1, "der Stand zeigt den Haken noch: weiter warten")
        waiting.apply(chores: [onDemand(ticks: [])], today: today)
        XCTAssertTrue(waiting.undos.isEmpty, "der Haken ist weg: zurückgenommen")
    }

    /// Eine Antwort, die nach der Bestätigung durch den Stand noch kommt (oder
    /// doppelt als Nachricht und User Info), gilt als schon beantwortet.
    func testConfirmationByTheStateMakesALateReplyADuplicate() {
        var (waiting, id) = waitingTick()
        waiting.apply(chores: [onDemand(ticks: [tick(id)])], today: today)
        XCTAssertTrue(waiting.answered.contains(id))
    }

    /// Ohne Antwort und ohne Stand endet die Zeile mit einer Meldung, auch eine,
    /// die schon vor dem Update hing (ohne erstes Senden: ab dem Start gezählt).
    func testWaitingEndsWithANoticeInsteadOfForever() {
        var (waiting, _) = waitingTick()
        waiting.chores[0].firstSentAt = nil
        let start = Date(timeIntervalSince1970: 1_797_400_000)
        waiting.fillFirstSent(now: start)
        XCTAssertEqual(waiting.giveUp(now: start.addingTimeInterval(60)), [])
        XCTAssertEqual(waiting.chores.count, 1)
        XCTAssertEqual(waiting.giveUp(now: start.addingTimeInterval(WatchChoreWaiting.answerTimeout)), ["Spülmaschine"])
        XCTAssertTrue(waiting.chores.isEmpty)
    }

    /// Andere Arten: Ist der Stand bei einer anderen Runde, wartet nichts mehr.
    func testOtherKindsEndWhenTheStateMovedOn() {
        let request = WatchChoreRequest(taskID: task, expectedDue: today, doneOn: today)
        var waiting = WatchChoreWaiting()
        waiting.chores = [PendingChore(request: request, title: "Bad", sentAt: .now, firstSentAt: .now)]
        let open = WatchChoreItem(id: task, title: "Bad", nextDue: today, earliest: today, points: 4, isDone: false)
        waiting.apply(chores: [open], today: today)
        XCTAssertEqual(waiting.chores.count, 1)
        let moved = WatchChoreItem(id: task, title: "Bad", nextDue: "2026-12-23", earliest: "2026-12-23", points: 4, isDone: false)
        waiting.apply(chores: [moved], today: today)
        XCTAssertTrue(waiting.chores.isEmpty)
    }
}

/// Zurücknehmen auf der Uhr auch bei Aufgaben, die nicht „bei Bedarf“ sind:
/// Das iPhone schickt dafür die Haken von heute mit.
@MainActor
final class WatchChoreUndoTicksTests: XCTestCase {
    func testRegularChoresCarryTodaysTicksWithOwnUndo() throws {
        let container = try TestStore.inMemory()
        let context = ModelContext(container)
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        context.insert(list)
        let today = PlainDay.string(from: .now)
        let bath = TodoTask(listID: list.id, title: "Bad putzen", sortOrder: 0)
        bath.updateSchedule(recurrence: .interval, weekdays: 0, intervalDays: 7, points: 4, reminderMinutes: nil, today: today)
        bath.nextDue = PlainDay.adding(7, to: today)
        context.insert(bath)
        let me = UUID()
        let mine = TaskCompletion(householdID: UUID(), listID: list.id, taskID: bath.id)
        mine.userID = me
        mine.points = 4
        mine.dueOn = today
        mine.doneOn = today
        mine.createdAt = .now
        context.insert(mine)
        let items = WatchListIntake.choreItems([bath], completions: [mine], today: today, me: me, now: .now)
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(item.todayTicks?.map(\.id), [mine.id])
        XCTAssertEqual(item.todayTicks?.first?.canUndo, true)
        XCTAssertEqual(item.todayTicks?.first?.name, "Du")
    }
}

/// Der große Knopf im Detail einer Aufgabe mit Punkten auf der Uhr.
final class WatchChoreDetailButtonTests: XCTestCase {
    func testDetailButtonForChore() {
        func state(pending: Bool = false, from: String? = nil, done: Bool = false, doneToday: Bool = false,
                   onDemand: Bool = false, inDoneToday: Bool = false) -> WatchChoreDetailButton {
            .forChore(isPending: pending, availableFrom: from, isDone: done, isDoneToday: doneToday,
                      isOnDemand: onDemand, inDoneToday: inDoneToday)
        }
        XCTAssertEqual(state(), .complete)
        XCTAssertEqual(state().title, "Abhaken")
        XCTAssertTrue(state().isEnabled)
        XCTAssertEqual(state(pending: true), .waiting)
        XCTAssertEqual(state(pending: true).title, "Wartet aufs iPhone")
        XCTAssertFalse(state(pending: true).isEnabled)
        XCTAssertEqual(state(from: "ab So").title, "Geht erst ab So")
        XCTAssertFalse(state(from: "ab So").isEnabled)
        XCTAssertEqual(state(done: true), .done)
        XCTAssertEqual(state(doneToday: true).title, "Schon erledigt")
        // Bei Bedarf: unter „Bei Bedarf“ immer abhakbar, auch wenn heute schon erledigt.
        XCTAssertEqual(state(doneToday: true, onDemand: true), .complete)
        XCTAssertEqual(state(doneToday: true, onDemand: true, inDoneToday: true), .done)
        XCTAssertEqual(state(pending: true, onDemand: true), .waiting)
    }

    func testDetailButtonForTick() {
        let own = WatchChoreTick(id: UUID(), at: .now, name: "Du", points: 2, canUndo: true)
        XCTAssertEqual(WatchChoreDetailButton.forTick(own, isUndoing: false), .undo)
        XCTAssertTrue(WatchChoreDetailButton.forTick(own, isUndoing: false).isEnabled)
        XCTAssertEqual(WatchChoreDetailButton.forTick(own, isUndoing: true).title, "Wartet aufs iPhone")
        var old = own
        old.canUndo = false
        XCTAssertEqual(WatchChoreDetailButton.forTick(old, isUndoing: false), .tooOld)
        XCTAssertEqual(WatchChoreDetailButton.forTick(old, isUndoing: false).reason,
                       "Zurücknehmen geht nur in den ersten 48 Stunden.")
        let other = WatchChoreTick(id: UUID(), at: .now, name: "Partner", points: 1, canUndo: false)
        XCTAssertEqual(WatchChoreDetailButton.forTick(other, isUndoing: false), .notOwn)
        XCTAssertFalse(WatchChoreDetailButton.forTick(other, isUndoing: false).isEnabled)
    }
}

#endif
