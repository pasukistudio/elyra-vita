@testable import Elyra_Vita
import SwiftData
import XCTest

@MainActor
final class ReviewFixesTests: XCTestCase {
    private func date(_ day: Int, _ hour: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    func testShoppingQuantityFollowsServings() {
        XCTAssertEqual(RecipeAmountScaler.quantity("200", from: 2, to: 6), 600)
        XCTAssertEqual(RecipeAmountScaler.quantity("1/2", from: 2, to: 4), 1)
        XCTAssertEqual(RecipeAmountScaler.quantity("etwas", from: 2, to: 6), 1)
        XCTAssertEqual(RecipeAmountScaler.quantity("1.000", from: 2, to: 2), 1000)
        XCTAssertEqual(RecipeAmountScaler.quantity("1.000", from: 2, to: 4), 2000)
    }

    func testFavoriteTakesOverEditedValues() {
        func food(_ calories: Double) -> NutritionFood {
            NutritionFood(
                id: "custom-1", name: "Quark", brand: "", unit: "g", caloriesPer100: calories,
                proteinPer100: 1, carbohydratesPer100: 1, fatPer100: 1, source: "custom"
            )
        }
        let favorite = FavoriteFood(food: food(950))
        favorite.update(from: food(95))
        XCTAssertEqual(favorite.caloriesPer100, 95)
    }

    func testWatchKeepsOneWeightPerDay() throws {
        let container = try ModelContainer(
            for: WeightEntry.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let morning = WatchWeightRequest(kilograms: 80, createdAt: date(14, 7))
        let evening = WatchWeightRequest(kilograms: 81, createdAt: date(14, 19))

        XCTAssertEqual(WatchWeightIntake.book(morning, in: context).reply?.outcome, .booked)
        XCTAssertEqual(WatchWeightIntake.book(evening, in: context).reply?.outcome, .booked)
        // Die ältere Messung kommt noch einmal an und darf die neuere nicht überschreiben.
        XCTAssertEqual(WatchWeightIntake.book(morning, in: context).reply?.outcome, .duplicate)

        let entries = try context.fetch(FetchDescriptor<WeightEntry>())
        XCTAssertEqual(entries.map(\.weightKilograms), [81])
    }
}
