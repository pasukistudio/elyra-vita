import XCTest
@testable import Elyra_Vita

final class BookingDayTitleTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)

    func testTodayHasNoSuffix() {
        XCTAssertEqual(BookingDayTitle.title("Wasser", for: .now, calendar: calendar), "Wasser")
    }

    func testYesterdayAndTomorrow() {
        let yesterday = calendar.date(byAdding: .day, value: -1, to: .now)!
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: .now)!
        XCTAssertEqual(BookingDayTitle.title("Gewicht", for: yesterday, calendar: calendar), "Gewicht · Gestern")
        XCTAssertEqual(BookingDayTitle.title("Gewicht", for: tomorrow, calendar: calendar), "Gewicht · Morgen")
    }

    func testOlderDayShowsDate() {
        let old = calendar.date(byAdding: .day, value: -10, to: .now)!
        XCTAssertTrue(BookingDayTitle.title("Mahlzeit", for: old, calendar: calendar).hasPrefix("Mahlzeit · "))
    }
}
