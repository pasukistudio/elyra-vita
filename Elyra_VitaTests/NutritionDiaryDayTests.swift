import XCTest
@testable import Elyra_Vita

/// Summen und Gruppierung des Tagebuchs je Mahlzeit.
final class NutritionDiaryDayTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)

    private func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func entry(_ name: String, _ meal: NutritionMealType, kcal: Double, protein: Double = 0, at date: Date) -> NutritionEntry {
        NutritionEntry(foodName: name, mealType: meal, amount: 100, unit: "g", calories: kcal, proteinGrams: protein, date: date)
    }

    func testCaloriesArePerMealAndRounded() {
        let day = NutritionDiaryDay(
            entries: [
                entry("Haferflocken", .breakfast, kcal: 320.4, at: date(11, 7)),
                entry("Kaffee", .breakfast, kcal: 44.7, at: date(11, 8)),
                entry("Linsen-Curry", .lunch, kcal: 540, at: date(11, 12)),
            ],
            day: date(11, 9),
            calendar: calendar
        )

        XCTAssertEqual(day.calories(for: .breakfast), 365)
        XCTAssertEqual(day.calories(for: .lunch), 540)
        XCTAssertEqual(day.calories(for: .dinner), 0)
        XCTAssertTrue(day.entries(for: .snack).isEmpty)
        XCTAssertEqual(day.calories, 905)
        XCTAssertEqual(day.remainingCalories(goal: 2200), 1295)
        XCTAssertEqual(day.remainingCalories(goal: 800), -105)
    }

    func testOnlyEntriesOfTheDayCount() {
        let day = NutritionDiaryDay(
            entries: [
                entry("Gestern", .dinner, kcal: 700, protein: 30, at: date(10, 19)),
                entry("Heute", .dinner, kcal: 500, protein: 20, at: date(11, 19)),
                entry("Morgen", .dinner, kcal: 600, protein: 25, at: date(12, 19)),
            ],
            day: date(11, 9),
            calendar: calendar
        )

        XCTAssertEqual(day.entries.map(\.foodName), ["Heute"])
        XCTAssertEqual(day.calories(for: .dinner), 500)
        XCTAssertEqual(day.total(\.proteinGrams), 20)
    }

    func testEntriesFollowTheDayAndNewestFirstWithinMeal() {
        let day = NutritionDiaryDay(
            entries: [
                entry("Snack", .snack, kcal: 100, at: date(11, 16)),
                entry("Abend", .dinner, kcal: 100, at: date(11, 19)),
                entry("Früh 1", .breakfast, kcal: 100, at: date(11, 7)),
                entry("Früh 2", .breakfast, kcal: 100, at: date(11, 9)),
                entry("Mittag", .lunch, kcal: 100, at: date(11, 12)),
            ],
            day: date(11, 9),
            calendar: calendar
        )

        XCTAssertEqual(day.entries.map(\.foodName), ["Früh 2", "Früh 1", "Mittag", "Abend", "Snack"])
        XCTAssertEqual(NutritionDiaryDay.meals, [.breakfast, .lunch, .dinner, .snack])
    }

    func testPortionsAreWrittenOut() {
        func detail(_ amount: Double) -> String {
            NutritionView().entryDetail(NutritionEntry(
                foodName: "Haferbrei", mealType: .breakfast, amount: amount, unit: "portion", calories: 380,
                proteinGrams: 0, carbohydratesGrams: 0, fatGrams: 0
            ))
        }
        XCTAssertEqual(detail(1), "1 Portion")
        XCTAssertEqual(detail(2), "2 Portionen")
    }
}
