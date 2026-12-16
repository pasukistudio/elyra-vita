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

    func testOhnePunkteKeineTrennung() {
        let list = TodoList(name: "Privat")
        let groups = ChoreDayGroups([TodoTask(listID: list.id, title: "a")], in: list, completions: [])
        XCTAssertFalse(groups.isSplit)
    }
}
