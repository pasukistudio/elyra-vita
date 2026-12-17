import XCTest
@testable import Elyra_Vita

@MainActor
final class ChoreDayGroupsTests: XCTestCase {
    private func chore(_ list: TodoList, _ title: String, due: String) -> TodoTask {
        let task = TodoTask(listID: list.id, title: title)
        task.recurrenceRawValue = "interval"
        task.nextDue = due
        return task
    }

    func testTrenntHeuteSpaeterUndOhnePunkte() {
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        let overdue = chore(list, "alt", due: "2026-12-15")
        let today = chore(list, "heute", due: "2026-12-17")
        let tomorrow = chore(list, "morgen", due: "2026-12-18")
        let done = chore(list, "erledigt", due: "2026-12-17")
        let plain = TodoTask(listID: list.id, title: "normal")
        let completion = TaskCompletion(householdID: UUID(), listID: list.id, taskID: done.id)
        completion.dueOn = "2026-12-17"

        let groups = ChoreDayGroups(
            [overdue, today, tomorrow, done, plain], in: list, completions: [completion], today: "2026-12-17")

        XCTAssertEqual(groups.due.map(\.title), ["alt", "heute"])
        XCTAssertEqual(groups.later.map(\.title), ["morgen", "erledigt"])
        XCTAssertEqual(groups.other.map(\.title), ["normal"])
        XCTAssertTrue(groups.isSplit)
    }

    /// Abschnitt und Listenansicht teilen sich diese Einteilung.
    func testListContentTrenntOffenErledigtUndZeigtAbschnitte() {
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        let later = chore(list, "später", due: "2099-01-01")
        let open = TodoTask(listID: list.id, title: "offen")
        let done = TodoTask(listID: list.id, title: "fertig")
        done.update(isCompleted: true)

        let content = TodoListContent(list: list, tasks: [later, open, done], completions: [])

        XCTAssertEqual(Set(content.open.map(\.title)), ["später", "offen"])
        XCTAssertEqual(content.completed.map(\.title), ["fertig"])
        XCTAssertEqual(content.visibleSections, [.due, .later, .other])
        XCTAssertNotNil(content.chore(for: later, working: []))
        XCTAssertNil(content.chore(for: open, working: []))
    }

    func testOhnePunkteKeineTrennung() {
        let list = TodoList(name: "Privat")
        let groups = ChoreDayGroups([TodoTask(listID: list.id, title: "a")], in: list, completions: [])
        XCTAssertFalse(groups.isSplit)
    }

    func testHeuteAbgehaktStehtBeiErledigtHeute() {
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        // Der Server hat die nächste Fälligkeit schon auf morgen gesetzt.
        let dishes = chore(list, "Spülmaschine", due: "2026-12-18")
        let yesterday = chore(list, "Müll", due: "2026-12-19")
        let open = chore(list, "Bad", due: "2026-12-17")
        func done(_ task: TodoTask, on day: String) -> TaskCompletion {
            let completion = TaskCompletion(householdID: UUID(), listID: list.id, taskID: task.id)
            completion.dueOn = day
            completion.doneOn = day
            return completion
        }
        let groups = ChoreDayGroups(
            [dishes, yesterday, open], in: list,
            completions: [done(dishes, on: "2026-12-17"), done(yesterday, on: "2026-12-16")],
            today: "2026-12-17"
        )
        XCTAssertEqual(groups.doneToday.map(\.title), ["Spülmaschine"])
        XCTAssertEqual(groups.due.map(\.title), ["Bad"])
        XCTAssertEqual(groups.later.map(\.title), ["Müll"], "gestern abgehakt ist nicht „Erledigt heute“")
        XCTAssertEqual(groups.openCount, 1, "gezählt wird nur „Heute dran“")
        XCTAssertTrue(groups.isSplit)
    }

    func testNurErledigtHeuteTrenntTrotzdem() {
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        let task = chore(list, "Müll", due: "2026-12-20")
        let completion = TaskCompletion(householdID: UUID(), listID: list.id, taskID: task.id)
        completion.doneOn = "2026-12-17"
        let groups = ChoreDayGroups([task], in: list, completions: [completion], today: "2026-12-17")
        XCTAssertTrue(groups.isSplit)
        XCTAssertEqual(groups.doneToday.map(\.title), ["Müll"])
    }

    func testAbschnitteInFesterReihenfolge() {
        XCTAssertEqual(
            ChoreSection.allCases.map(\.title),
            ["Heute dran", "Diese Woche", "Diesen Monat", "Einmalig", "Bei Bedarf", "Später", "Erledigt heute",
             "Ohne Punkte"]
        )
    }

    // MARK: Uhr

    private func item(_ title: String, due: String, period: String? = nil, isDone: Bool = false,
                      lastDoneOn: String? = nil) -> WatchChoreItem {
        WatchChoreItem(id: UUID(), title: title, nextDue: due, earliest: due, points: 2, isDone: isDone,
                       period: period, lastDoneOn: lastDoneOn)
    }

    func testUhrSortiertInAbschnitte() {
        let today = "2026-12-17"
        let items = [
            item("Bad", due: "2026-12-16"),
            item("Saugen", due: "2026-12-20", period: "week"),
            item("Handtücher", due: "2026-12-21", period: "week", isDone: true, lastDoneOn: "2026-12-15"),
            item("Kühlschrank", due: "2026-12-31", period: "month"),
            item("Spülmaschine", due: "2026-12-18", lastDoneOn: today),
            item("Fenster", due: "2026-12-22"),
            item("Wäsche", due: today, isDone: true, lastDoneOn: "2026-12-16"),
        ]
        let sections = WatchChoreSections(
            items, item: { $0 }, isDone: \.isDone,
            isOpen: { !$0.isDone && WatchChoreDay.isDue($0.nextDue, today: today) },
            isDoneToday: { $0.lastDoneOn == today }
        )
        XCTAssertEqual(sections.due.map(\.title), ["Bad"])
        XCTAssertEqual(sections.week.map(\.title), ["Saugen", "Handtücher"], "erreichte zuletzt")
        XCTAssertEqual(sections.month.map(\.title), ["Kühlschrank"])
        XCTAssertEqual(sections.doneToday.map(\.title), ["Spülmaschine"])
        XCTAssertEqual(sections.later.map(\.title), ["Fenster", "Wäsche"], "abgehakte zuletzt")
    }

    func testUhrKurzerHinweisAbWann() {
        XCTAssertEqual(WatchChoreDay.shortPhrase("2026-12-18", today: "2026-12-17"), "ab morgen")
        XCTAssertEqual(WatchChoreDay.shortPhrase("2026-12-20", today: "2026-12-17"), "ab So")
        XCTAssertEqual(WatchChoreDay.shortPhrase("2026-12-17", today: "2026-12-17"), "ab heute")
    }

    func testStandFuerDieUhrNenntDenLetztenHaken() throws {
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        let task = chore(list, "Müll", due: "2026-12-20")
        let completion = TaskCompletion(householdID: UUID(), listID: list.id, taskID: task.id)
        completion.dueOn = "2026-12-17"
        completion.doneOn = "2026-12-17"
        let items = WatchListIntake.choreItems([task], completions: [completion], today: "2026-12-17")
        XCTAssertEqual(items.first?.lastDoneOn, "2026-12-17")
        let none = WatchListIntake.choreItems([task], completions: [], today: "2026-12-17")
        XCTAssertNil(none.first?.lastDoneOn)
    }
}
