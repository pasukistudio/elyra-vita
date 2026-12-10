import XCTest
@testable import Elyra_Vita

final class MealSuggestionTests: XCTestCase {
    private func meal(_ hour: Int, _ minute: Int) -> NutritionMealType {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: hour, minute: minute))!
        return NutritionMealType.suggested(at: date, calendar: calendar)
    }

    func testMealFollowsTheClock() {
        XCTAssertEqual(meal(7, 30), .breakfast)
        XCTAssertEqual(meal(10, 29), .breakfast)
        XCTAssertEqual(meal(12, 15), .lunch)
        XCTAssertEqual(meal(15, 20), .snack)
        XCTAssertEqual(meal(19, 0), .dinner)
        XCTAssertEqual(meal(23, 0), .snack)
        XCTAssertEqual(meal(3, 0), .snack)
    }
}
