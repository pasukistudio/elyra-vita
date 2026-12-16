#if DEBUG
import Supabase
import SwiftData
import XCTest
@testable import Elyra_Vita

// MARK: - Regeln, Liste, Zeile, Uhr

/// Aufgaben „bei Bedarf“: nie fällig, mehrmals am Tag, 30 Minuten Abstand.
@MainActor
final class OnDemandRulesTests: XCTestCase {
    private let berlin: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    private func makeList() -> TodoList {
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        return list
    }

    private func onDemand(_ title: String, in list: TodoList, points: Int = 2) -> TodoTask {
        let task = TodoTask(listID: list.id, title: title)
        task.updateSchedule(recurrence: .onDemand, weekdays: 0, intervalDays: 1, points: points, reminderMinutes: 540,
                            today: "2026-12-14")
        return task
    }

    private func completion(_ task: TodoTask, at date: Date, by user: UUID? = nil) -> TaskCompletion {
        let done = TaskCompletion(householdID: UUID(), listID: task.listID, taskID: task.id)
        done.doneOn = PlainDay.string(from: date, calendar: berlin)
        done.dueOn = done.doneOn
        done.userID = user
        done.points = task.points
        done.createdAt = date
        return done
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        berlin.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    func testPlanHasNoDueDateReminderOrDays() {
        let list = makeList()
        let task = onDemand("Waschmaschine", in: list)
        XCTAssertEqual(TodoRecurrence(rawValue: "on_demand"), .onDemand)
        XCTAssertEqual(task.recurrence.title, "Bei Bedarf")
        XCTAssertEqual(task.nextDue, "2026-12-14", "Beginn des Plans")
        XCTAssertNil(task.reminderMinutes, "Bei Bedarf erinnert nie")
        XCTAssertEqual(task.weekdaysMask, 0)
        XCTAssertEqual(task.times, 0)
        XCTAssertNil(task.sortDate, "keine Fälligkeit für die Reihenfolge")
        XCTAssertTrue(task.isChore(in: list))
        XCTAssertEqual(ChoreFormat.schedule(of: task), "Bei Bedarf")
        XCTAssertFalse(TodoRecurrenceRules.canSkip(recurrence: .onDemand, nextDue: "2026-12-01", today: "2026-12-16"))

        // Gleiche Art noch einmal gespeichert: Der Plan bleibt, wie der Server ihn führt.
        task.updateSchedule(recurrence: .onDemand, weekdays: 0, intervalDays: 1, points: 3, reminderMinutes: nil,
                            today: "2026-12-20")
        XCTAssertEqual(task.nextDue, "2026-12-14")
        XCTAssertEqual(task.points, 3)
    }

    func testUploadValidation() throws {
        let list = makeList()
        let task = onDemand("Spülmaschine", in: list)
        let row = try XCTUnwrap(SyncLocalStore.rowsInMemory(task))
        XCTAssertEqual(row.int("cooldown_minutes"), 30)
        XCTAssertEqual(row["reminder_minutes"], .null)
        XCTAssertTrue(TodoRecurrenceRules.isValidTaskRow(row))

        var missing = row
        missing["cooldown_minutes"] = nil
        XCTAssertFalse(TodoRecurrenceRules.isValidTaskRow(missing), "nur an einen Server, der die Art kennt")
        var weekday = row
        weekday["weekday"] = .int(3)
        XCTAssertFalse(TodoRecurrenceRules.isValidTaskRow(weekday))
        var reminder = row
        reminder["reminder_minutes"] = .int(540)
        XCTAssertFalse(TodoRecurrenceRules.isValidTaskRow(reminder))

        let weekly = TodoTask(listID: list.id, title: "Müll")
        weekly.updateSchedule(recurrence: .weekly, weekdays: WeekdayMask.of([1]), intervalDays: 1, points: 1,
                              reminderMinutes: nil, today: "2026-12-14")
        var weeklyRow = try XCTUnwrap(SyncLocalStore.rowsInMemory(weekly))
        XCTAssertEqual(weeklyRow["cooldown_minutes"], .null)
        XCTAssertTrue(TodoRecurrenceRules.isValidTaskRow(weeklyRow))
        weeklyRow["cooldown_minutes"] = .int(30)
        XCTAssertFalse(TodoRecurrenceRules.isValidTaskRow(weeklyRow), "Abstand nur bei Bedarf")
        // Ein Server ohne die Art bekommt die Spalte nicht.
        XCTAssertNil(SyncLocalStore.row(row, in: .todoTasks, format: 3)["cooldown_minutes"])
    }

    func testCooldownCountsFromTheLastTickOfAnyone() {
        let list = makeList()
        let task = onDemand("Waschmaschine", in: list)
        let first = completion(task, at: date(16, 14, 5))
        let state = task.onDemand(completions: [first], today: "2026-12-16")
        XCTAssertEqual(state?.doneTodayCount, 1)
        XCTAssertEqual(state?.waitsUntil(now: date(16, 14, 20)), date(16, 14, 35))
        XCTAssertNil(state?.waitsUntil(now: date(16, 14, 35)), "nach genau 30 Minuten geht es wieder")
        XCTAssertEqual(ChoreFormat.again(date(16, 14, 35), now: date(16, 14, 20), calendar: berlin), "wieder ab 14:35")
        XCTAssertEqual(ChoreFormat.again(date(17, 0, 5), now: date(16, 23, 40), calendar: berlin),
                       "wieder ab morgen 0:05")
        XCTAssertNil(onDemand("Neu", in: list).onDemand(completions: [], today: "2026-12-16")?.waitsUntil())
    }

    func testOwnSectionNeverDueAndTodayAlsoUnderDoneToday() {
        let list = makeList()
        let washer = onDemand("Waschmaschine", in: list)
        let dishes = onDemand("Spülmaschine", in: list)
        let bath = TodoTask(listID: list.id, title: "Bad")
        bath.updateSchedule(recurrence: .weekly, weekdays: WeekdayMask.all, intervalDays: 1, points: 3,
                            reminderMinutes: nil, today: "2026-12-14")
        let done = [completion(washer, at: date(16, 9)), completion(washer, at: date(16, 11))]
        let groups = ChoreDayGroups([washer, dishes, bath], in: list, completions: done, today: "2026-12-16")
        XCTAssertEqual(groups.onDemand.map(\.title), ["Waschmaschine", "Spülmaschine"])
        XCTAssertEqual(groups.doneToday.map(\.title), ["Waschmaschine"], "heute abgehakt, bleibt trotzdem bei Bedarf")
        XCTAssertEqual(groups.due.map(\.title), ["Bad"])
        XCTAssertEqual(groups.openCount, 1, "bei Bedarf zählt nicht bei „offen“")
        XCTAssertTrue(groups.isSplit)
        XCTAssertEqual(ChoreSection.onDemand.title, "Bei Bedarf")
        XCTAssertFalse(ChoreSection.onDemand.countsAsOpen)
    }

    func testRowIsOpenUnderOnDemandAndDoneUnderDoneToday() {
        let list = makeList()
        let washer = onDemand("Waschmaschine", in: list)
        let me = UUID()
        let now = date(16, 14, 20)
        // Der Plan begann vor Tagen: trotzdem nie überfällig.
        let done = [completion(washer, at: date(16, 9), by: me), completion(washer, at: date(16, 14, 5), by: me)]
        let open = ChoreRowState.make(for: washer, completions: done, me: me, isWorking: false, section: .onDemand,
                                      now: now, calendar: berlin)
        XCTAssertNil(open.doneToday)
        XCTAssertFalse(open.isDoneForCurrentDue)
        XCTAssertFalse(open.isOverdue)
        XCTAssertFalse(open.canSkip)
        XCTAssertEqual(open.onDemand?.waitsUntil(now: now), date(16, 14, 35))
        XCTAssertEqual(open.onDemand?.doneTodayCount, 2)
        XCTAssertTrue(open.canUndoLast)

        let today = ChoreRowState.make(for: washer, completions: done, me: me, isWorking: false, section: .doneToday,
                                       now: now, calendar: berlin)
        XCTAssertEqual(today.doneToday?.createdAt, date(16, 14, 5))
        XCTAssertTrue(today.canUndoDoneToday)
    }

    func testNoReminders() {
        let list = makeList()
        let washer = onDemand("Waschmaschine", in: list)
        washer.reminderMinutes = 9 * 60 // so etwa von einem älteren Stand
        XCTAssertTrue(ChoreReminders.plan(tasks: [washer], lists: [list], completions: [], now: date(16, 7),
                                          calendar: berlin).isEmpty)
    }

    func testWatchItemsAndSections() throws {
        let list = makeList()
        let washer = onDemand("Waschmaschine", in: list)
        let dishes = onDemand("Spülmaschine", in: list)
        let last = completion(washer, at: date(16, 14, 5))
        let items = WatchListIntake.choreItems([washer, dishes], completions: [last], today: "2026-12-16")
        let byTitle = Dictionary(uniqueKeysWithValues: items.map { ($0.title, $0) })
        let item = try XCTUnwrap(byTitle["Waschmaschine"])
        XCTAssertTrue(item.isOnDemand)
        XCTAssertFalse(item.isDone)
        XCTAssertEqual(item.nextDue, WatchChoreItem.onDemandDue, "eine ältere Uhr zeigt sie nie als fällig")
        XCTAssertEqual(item.earliest, "2026-12-16")
        XCTAssertEqual(item.availableAt, date(16, 14, 35))
        XCTAssertEqual(item.lastDoneOn, "2026-12-16")
        XCTAssertNil(try XCTUnwrap(byTitle["Spülmaschine"]).availableAt)

        let sections = WatchChoreSections(items, item: { $0 }, isDone: \.isDone,
                                          isOpen: { WatchChoreDay.isDue($0.nextDue, today: "2026-12-16") },
                                          isDoneToday: { $0.lastDoneOn == "2026-12-16" })
        XCTAssertEqual(Set(sections.onDemand.map(\.title)), ["Waschmaschine", "Spülmaschine"])
        XCTAssertEqual(sections.doneToday.map(\.title), ["Waschmaschine"])
        XCTAssertTrue(sections.due.isEmpty)
        XCTAssertTrue(sections.later.isEmpty)

        // Eine ältere Uhr ohne die neuen Felder liest den Stand trotzdem.
        let data = try JSONEncoder().encode(item)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        legacy["onDemand"] = nil
        legacy["availableAt"] = nil
        let decoded = try JSONDecoder().decode(WatchChoreItem.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertFalse(decoded.isOnDemand)
        XCTAssertFalse(WatchChoreDay.isDue(decoded.nextDue, today: "2026-12-16"))
        // Eine ältere Anfrage ohne Zeitpunkt kommt an.
        let request = WatchChoreRequest(taskID: washer.id, expectedDue: WatchChoreItem.onDemandDue, doneOn: "2026-12-16")
        XCTAssertNil(try JSONDecoder().decode(WatchChoreRequest.self, from: JSONEncoder().encode(request)).tappedAt)
    }

    func testServerMessages() {
        let again = PostgrestError(details: "2026-12-16T13:35:00Z", message: "too soon")
        XCTAssertEqual(ChoreMessages.againAt(again), date(16, 14, 35))
        XCTAssertEqual(ChoreMessages.text(for: again, now: date(16, 14, 20), calendar: berlin),
                       "Das wurde gerade erst abgehakt, wieder ab 14:35.")
        XCTAssertEqual(ChoreMessages.text(forServerMessage: "too soon"),
                       "Das wurde gerade erst abgehakt. Derselbe Haken geht erst 30 Minuten danach wieder.")
        XCTAssertTrue(ChoreMessages.needsRefresh(again))
    }
}

// MARK: - Abhaken, Uhr, Abgleich, ältere App-Stände

@MainActor
final class OnDemandSyncTests: XCTestCase {
    private let anna = UUID()
    private let sophie = UUID()
    private let household = UUID()
    private let today = PlainDay.string(from: .now)

    private func serverRow(_ server: FakeSyncBackend, _ id: UUID) throws -> SyncRow {
        try XCTUnwrap(server.tables[.todoTasks]?[SyncFormat.key(id)])
    }

    /// Eine geteilte Punkte-Liste mit einer Aufgabe „bei Bedarf“ auf beiden Geräten.
    private func sharedWasher() async throws -> (FakeSyncBackend, Device, Device, TodoTask) {
        let server = FakeSyncBackend()
        server.addMember(anna, to: household)
        server.addMember(sophie, to: household)
        let a = try Device(backend: server, user: anna)
        let s = try Device(backend: server, user: sophie)
        try await a.sync()
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        let task = TodoTask(listID: list.id, title: "Waschmaschine")
        task.updateSchedule(recurrence: .onDemand, weekdays: 0, intervalDays: 1, points: 2, reminderMinutes: nil,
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

    func testSeveralTicksADayWithThirtyMinutesInBetween() async throws {
        let (server, a, _, washer) = try await sharedWasher()
        XCTAssertEqual(washer.recurrence, .onDemand)
        let backend = FakeChoreBackend(server: server, user: anna, today: today)
        let actions = ChoreActions(backend: backend, isSignedIn: { true }) {}

        let start = Date.now
        let first = await actions.complete(washer, in: a.context, now: start)
        XCTAssertTrue(first)
        // Gleich danach: Die App sagt es, ohne den Server zu fragen.
        let calls = backend.calls
        let again = await actions.complete(washer, in: a.context, now: start.addingTimeInterval(60))
        XCTAssertFalse(again)
        XCTAssertEqual(backend.calls, calls)
        XCTAssertTrue(actions.errorMessage?.hasPrefix("Das wurde gerade erst abgehakt, wieder ab ") == true)

        // 31 Minuten später: der zweite Haken am selben Tag, wieder mit Punkten.
        let later = start.addingTimeInterval(31 * 60)
        backend.now = later
        let second = await actions.complete(washer, in: a.context, now: later)
        XCTAssertTrue(second)
        let completions = try a.context.fetch(FetchDescriptor<TaskCompletion>())
        XCTAssertEqual(completions.count, 2)
        XCTAssertEqual(completions.map(\.points), [2, 2])
        try await a.sync()
        XCTAssertEqual(washer.nextDue, today, "Abhaken ändert den Plan nicht")
        XCTAssertEqual(washer.recurrence, .onDemand)
    }

    /// Hat jemand anderes gerade abgehakt, lehnt der Server ab und nennt die Zeit.
    func testServerRejectsATickRightAfterSomeoneElse() async throws {
        let (server, a, _, washer) = try await sharedWasher()
        let start = try XCTUnwrap(washer.nextDue)
        let sophies = FakeChoreBackend(server: server, user: sophie, today: today)
        _ = try await sophies.complete(id: UUID(), task: washer.id, expectedDue: start, doneOn: today)

        let backend = FakeChoreBackend(server: server, user: anna, today: today)
        var refreshed = 0
        let actions = ChoreActions(backend: backend, isSignedIn: { true }) { refreshed += 1 }
        let done = await actions.complete(washer, in: a.context)
        XCTAssertFalse(done)
        XCTAssertTrue(actions.errorMessage?.hasPrefix("Das wurde gerade erst abgehakt, wieder ab ") == true,
                      actions.errorMessage ?? "")
        XCTAssertEqual(refreshed, 1, "danach neu laden, damit der Haken der anderen erscheint")
        XCTAssertEqual(server.completionRows.count, 1)
    }

    /// Ein Haken von der Uhr, der erst ankommt, als schon jemand anderes abgehakt
    /// hat, geht nicht still verloren: Die Uhr bekommt eine Meldung.
    func testLateWatchTickIsReportedNotLost() async throws {
        let (server, a, _, washer) = try await sharedWasher()
        let intake = WatchChoreIntake(backend: FakeChoreBackend(server: server, user: anna, today: today),
                                      isSignedIn: { true }) {}
        // Die Uhr schickt keinen Tag des Plans; das iPhone nimmt den Beginn des Plans.
        var replies: [WatchChoreReply] = []
        let tap = WatchChoreRequest(taskID: washer.id, expectedDue: WatchChoreItem.onDemandDue, doneOn: today,
                                    tappedAt: .now)
        await intake.complete(tap, in: a.context) { replies.append($0) }
        XCTAssertEqual(replies.map(\.outcome), [.done])
        XCTAssertEqual(server.completionRows.first?.value.string("due_on"), today)

        // Sophie hakt ab, dann kommt Annas Haken von vor 20 Minuten an.
        server.completionRows.removeAll()
        let sophies = FakeChoreBackend(server: server, user: sophie, today: today)
        _ = try await sophies.complete(id: UUID(), task: washer.id, expectedDue: try XCTUnwrap(washer.nextDue),
                                       doneOn: today)
        replies = []
        let late = WatchChoreRequest(taskID: washer.id, expectedDue: WatchChoreItem.onDemandDue, doneOn: today,
                                     tappedAt: Date.now.addingTimeInterval(-20 * 60))
        await intake.complete(late, in: a.context) { replies.append($0) }
        let reply = try XCTUnwrap(replies.first)
        XCTAssertEqual(reply.outcome, .failed)
        XCTAssertFalse(reply.keepsID)
        XCTAssertTrue(reply.message?.hasPrefix("Nicht gezählt: Dein Haken von ") == true, reply.message ?? "")
        XCTAssertTrue(reply.message?.contains("wieder ab ") == true)
        XCTAssertEqual(server.completionRows.count, 1)
    }

    // MARK: Abgleich

    /// Server mit Anzahl, aber ohne „bei Bedarf“; zwei Geräte desselben Kontos.
    private func twoDevicesBeforeTheMigration() async throws -> (FakeSyncBackend, Device, Device, TodoTask) {
        let server = FakeSyncBackend()
        server.supportsOnDemand = false
        let a = try Device(backend: server, user: anna)
        let b = try Device(backend: server, user: anna)
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        a.context.insert(list)
        let task = TodoTask(listID: list.id, title: "Spülmaschine")
        task.updateSchedule(recurrence: .interval, weekdays: 0, intervalDays: 1, points: 1, reminderMinutes: nil,
                            today: today)
        a.context.insert(task)
        try a.context.save()
        try await a.sync()
        try await b.sync()
        return (server, a, b, task)
    }

    func testWithoutServerSupportNothingChanges() async throws {
        let (server, a, _, task) = try await twoDevicesBeforeTheMigration()
        XCTAssertEqual(a.engine.store.load().format, 3)
        XCTAssertFalse(a.engine.store.load().includesOnDemand)
        XCTAssertNil(try serverRow(server, task.id)["cooldown_minutes"], "Die Spalte geht nicht an einen Server ohne sie")
        // Eine Aufgabe „bei Bedarf“ (nur denkbar, wenn sie trotzdem entsteht) bleibt auf dem Gerät.
        task.updateSchedule(recurrence: .onDemand, weekdays: 0, intervalDays: 1, points: 1, reminderMinutes: nil,
                            today: today)
        try a.context.save()
        let report = try await a.sync()
        XCTAssertEqual(report.uploaded, 0)
        XCTAssertEqual(try serverRow(server, task.id).string("recurrence"), "interval")
    }

    /// Nach dem Update der App und der Migration: Nichts geht fälschlich hoch,
    /// „bei Bedarf“ vom anderen Gerät kommt an, zurück geht der Abstand leer.
    func testUpgradeUploadsNothingAndCarriesTheKind() async throws {
        let (server, a, b, task) = try await twoDevicesBeforeTheMigration()
        server.supportsOnDemand = true

        let first = try await b.sync()
        XCTAssertEqual(first.uploaded, 0, "Beim Umstieg darf nichts hochgehen")
        XCTAssertEqual(b.engine.store.load().format, 4)
        let mine = try XCTUnwrap(b.tasks().first)
        mine.updateSchedule(recurrence: .onDemand, weekdays: 0, intervalDays: 1, points: 1, reminderMinutes: nil,
                            today: today)
        try b.context.save()
        let upload = try await b.sync()
        XCTAssertEqual(upload.uploaded, 1)
        let row = try serverRow(server, task.id)
        XCTAssertEqual(row.string("recurrence"), "on_demand")
        XCTAssertEqual(row.int("cooldown_minutes"), 30)
        XCTAssertEqual(row["reminder_minutes"], .null)

        let report = try await a.sync()
        XCTAssertEqual(report.uploaded, 0)
        let copy = try XCTUnwrap(a.tasks().first)
        XCTAssertEqual(copy.recurrence, .onDemand)
        let quiet = try await a.sync()
        XCTAssertEqual(quiet, SyncReport())

        copy.updateSchedule(recurrence: .weekly, weekdays: WeekdayMask.of([6]), intervalDays: 1, points: 1,
                            reminderMinutes: nil, today: today)
        try a.context.save()
        try await a.sync()
        XCTAssertEqual(try serverRow(server, task.id)["cooldown_minutes"], .null)
        XCTAssertEqual(try serverRow(server, task.id).string("recurrence"), "weekly")
    }

    /// Vor dem Umstieg hier geändert (nur der Titel): Die Änderung geht hoch,
    /// „bei Bedarf“ von den anderen bleibt.
    func testPendingEditFromBeforeTheUpgradeKeepsTheKind() async throws {
        let (server, a, b, task) = try await twoDevicesBeforeTheMigration()
        try XCTUnwrap(a.tasks().first).update(title: "Spülmaschine ausräumen")
        try a.context.save()

        server.supportsOnDemand = true
        try await b.sync()
        try XCTUnwrap(b.tasks().first)
            .updateSchedule(recurrence: .onDemand, weekdays: 0, intervalDays: 1, points: 1, reminderMinutes: nil,
                            today: today)
        try b.context.save()
        try await b.sync()

        let report = try await a.sync()
        XCTAssertEqual(report.uploaded, 1)
        let row = try serverRow(server, task.id)
        XCTAssertEqual(row.string("title"), "Spülmaschine ausräumen")
        XCTAssertEqual(row.string("recurrence"), "on_demand")
        XCTAssertEqual(try a.tasks().first?.recurrence, .onDemand)
        XCTAssertTrue(a.engine.store.load().pendingOnDemandMerge.isEmpty)
    }

    /// Eine App, die „bei Bedarf“ nicht kennt, speichert die Aufgabe als
    /// einmalige (ohne `cooldown_minutes`): Der Server behält den Plan, der Titel gilt.
    func testOldAppCannotDestroyThePlan() async throws {
        let (server, a, _, washer) = try await sharedWasher()
        var row = try serverRow(server, washer.id).filter {
            !["cooldown_minutes", "change_seq", "updated_at", "deleted_at"].contains($0.key)
        }
        row["title"] = .string("Wäsche aufhängen")
        row["recurrence"] = .string("none")
        row["next_due"] = .null
        row["is_completed"] = .bool(true)
        try await server.backend(for: sophie).upsert([row], into: .todoTasks)

        let stored = try serverRow(server, washer.id)
        XCTAssertEqual(stored.string("recurrence"), "on_demand")
        XCTAssertEqual(stored.int("cooldown_minutes"), 30)
        XCTAssertEqual(stored.bool("is_completed"), false)
        let report = try await a.sync()
        XCTAssertEqual(report.uploaded, 0)
        XCTAssertEqual(washer.title, "Wäsche aufhängen")
        XCTAssertEqual(washer.recurrence, .onDemand)
    }
}
#endif
