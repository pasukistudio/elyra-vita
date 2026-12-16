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
}
