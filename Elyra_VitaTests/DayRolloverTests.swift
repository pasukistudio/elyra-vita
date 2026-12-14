@testable import Elyra_Vita
import XCTest

final class DayRolloverTests: XCTestCase {
    private let calendar = Calendar.current

    private func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    func testTodayMovesAlongAfterMidnight() {
        let result = DayRollover.selectedDate(date(13, 21), lastActive: date(13, 22), now: date(14, 7))
        XCTAssertEqual(result, date(14, 7))
    }

    func testChosenDayStays() {
        let result = DayRollover.selectedDate(date(10, 12), lastActive: date(13, 22), now: date(14, 7))
        XCTAssertEqual(result, date(10, 12))
    }

    func testSameDayKeepsSelection() {
        let result = DayRollover.selectedDate(date(14, 8), lastActive: date(14, 8), now: date(14, 20))
        XCTAssertEqual(result, date(14, 8))
    }
}
