import XCTest
@testable import Elyra_Vita

final class DoneTodayOrderTests: XCTestCase {
    func testOwnTicksComeFirstThenOthersByPerson() {
        func tick(_ name: String, _ minute: Double) -> WatchChoreTick {
            WatchChoreTick(id: UUID(), at: Date(timeIntervalSince1970: minute * 60), name: name, points: 1, canUndo: false)
        }
        let sorted = [tick("Anna", 5), tick("Du", 1), tick("Ben", 3), tick("Du", 4), tick("Anna", 9)]
            .sorted(by: WatchChoreTick.precedes)
        XCTAssertEqual(sorted.map(\.name), ["Du", "Du", "Anna", "Anna", "Ben"])
        XCTAssertEqual(sorted.map { Int($0.at.timeIntervalSince1970 / 60) }, [4, 1, 9, 5, 3])
    }

    #if DEBUG
    /// Das iPhone sortiert die anderen wie die Uhr nach Namen; früher nach
    /// Konto-ID, sodass die Reihenfolge auf beiden Geräten verschieden war.
    @MainActor
    func testPhoneOrdersOthersByNameLikeTheWatch() {
        let me = UUID()
        // Konto-IDs absichtlich in umgekehrter Reihenfolge der Namen.
        let ben = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let anna = UUID(uuidString: "FFFFFFFF-0000-0000-0000-000000000001")!
        let savedNames = ChoreNames.demoNames
        ChoreNames.demoNames = [ben: "Ben", anna: "anna"]
        defer { ChoreNames.demoNames = savedNames }

        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        let task = TodoTask(listID: list.id, title: "Spülmaschine")
        task.recurrenceRawValue = "on_demand"
        task.nextDue = "2026-12-01"
        func done(by user: UUID, minute: Double) -> TaskCompletion {
            let completion = TaskCompletion(householdID: UUID(), listID: list.id, taskID: task.id)
            completion.userID = user
            completion.doneOn = "2026-12-16"
            completion.dueOn = "2026-12-16"
            completion.createdAt = Date(timeIntervalSince1970: minute * 60)
            return completion
        }
        let completions = [done(by: ben, minute: 5), done(by: me, minute: 1), done(by: anna, minute: 3)]
        let groups = ChoreDayGroups([task], in: list, completions: completions, today: "2026-12-16")
        let phone = groups.ticks(completions: completions, me: me, today: "2026-12-16")
            .map { ChoreNames.name(for: $0.completion.userID, me: me) }
        XCTAssertEqual(phone, ["Du", "anna", "Ben"])

        let watch = completions.map {
            WatchChoreTick(id: $0.id, at: $0.createdAt, name: ChoreNames.name(for: $0.userID, me: me), points: 1, canUndo: false)
        }.sorted(by: WatchChoreTick.precedes).map(\.name)
        XCTAssertEqual(watch, phone, "gleiche Reihenfolge auf iPhone und Uhr")
    }
    #endif
}
