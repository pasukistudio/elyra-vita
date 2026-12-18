import UserNotifications
import XCTest
@testable import Elyra_Vita

// MARK: - DataAccuracyTests

/// Sichert Stellen ab, an denen falsche Nährwerte entstehen könnten.
@MainActor
final class DataAccuracyTests: XCTestCase {
    func testSolidProductsAreNotTreatedAsLiquids() {
        let solids = [
            "Schokolade", "Vollkornbrot", "Joghurt Low Fat", "Gouda Holland", "Butter",
            "Wassermelone", "Sirupwaffeln", "Thunfisch in Öl", "Schokolade mit Milch", "Milchschokolade",
        ]
        for name in solids {
            XCTAssertFalse(LiquidProductDetector.isLiquid(name: name, quantity: nil), name)
        }
    }

    func testDrinksAreTreatedAsLiquids() {
        let liquids = ["Vollmilch", "Apfelsaft", "Mineralwasser", "Olivenöl", "Hafer Drink", "Cola", "Apfelessig"]
        for name in liquids {
            XCTAssertTrue(LiquidProductDetector.isLiquid(name: name, quantity: nil), name)
        }
    }

    func testPackageQuantityWinsOverName() {
        XCTAssertTrue(LiquidProductDetector.isLiquid(name: "Gazpacho", quantity: "1 l"))
        XCTAssertTrue(LiquidProductDetector.isLiquid(name: "Eistee", quantity: "330ml"))
        XCTAssertFalse(LiquidProductDetector.isLiquid(name: "Kondensmilch gezuckert", quantity: "400 g"))
        XCTAssertFalse(LiquidProductDetector.isLiquid(name: "Linsen", quantity: "1 kg"))
    }

    func testIngredientsAreNotMatchedByWordParts() {
        for name in ["Basmatireis", "Weizenmehl", "Eiswürfel", "Speiseöl", "Eiweißpulver", "ein Schuss Öl"] {
            XCTAssertEqual(totals(for: name).recognizedIngredients, 0, name)
        }
    }

    func testIngredientsAreMatchedByWholeWords() {
        let expected = [
            "Ei": "egg", "Eier": "egg", "frische Eier": "egg", "Bananen": "banana",
            "Äpfel": "apple", "Reis": "rice-cooked", "Haferflocken": "oatmeal", "Milch": "milk",
        ]
        for (name, foodID) in expected {
            guard let food = NutritionFood.localCatalog.first(where: { $0.id == foodID }) else {
                return XCTFail("Lebensmittel \(foodID) fehlt")
            }
            let result = totals(for: name)
            XCTAssertEqual(result.recognizedIngredients, 1, name)
            XCTAssertEqual(result.calories, food.caloriesPer100, accuracy: 0.001, name)
        }
    }

    private func totals(for name: String) -> RecipeNutritionTotals {
        RecipeNutritionCalculator().calculate(
            ingredients: [RecipeIngredientValue(amount: "100", unit: "g", name: name)],
            foods: NutritionFood.localCatalog,
            servings: 1
        )
    }

    // MARK: - Zahlen

    func testNumbersAreReadInGermanAndEnglishNotation() {
        let expected: [(String, Double?)] = [
            ("1,5", 1.5), ("1.5", 1.5), ("72,5", 72.5), ("0,25", 0.25), ("0.500", 0.5),
            ("1.000", 1000), ("2.500", 2500), ("1.000,5", 1000.5), ("12.345.678", 12_345_678),
            ("100", 100), (" 3 ", 3), ("", nil), ("abc", nil), ("1,5,5", nil),
        ]
        for (text, value) in expected {
            XCTAssertEqual(NutritionNumberParser.parse(text), value, "„\(text)“")
        }
    }

    func testFormattedNumbersCanBeReadBack() {
        for value in [0.5, 1, 12.25, 1250.5, 99.9] {
            XCTAssertEqual(
                NutritionNumberParser.parse(NutritionNumberParser.format(value)) ?? -1,
                value,
                accuracy: 0.01
            )
        }
    }

    func testQuickShoppingEntryReadsAmountUnitAndName() {
        let thousand = QuickShoppingEntry("1.000 g Mehl")
        XCTAssertEqual(thousand.quantity, 1000)
        XCTAssertEqual(thousand.unit, "g")
        XCTAssertEqual(thousand.name, "Mehl")

        let plain = QuickShoppingEntry("Tomaten")
        XCTAssertEqual(plain.quantity, 1)
        XCTAssertEqual(plain.unit, "Stück")
    }

    func testQuickShoppingEntryKeepsNamesStartingWithDigits() {
        for name in ["7up", "100% Orangensaft"] {
            let entry = QuickShoppingEntry(name)
            XCTAssertEqual(entry.name, name)
            XCTAssertEqual(entry.quantity, 1)
        }
        let glued = QuickShoppingEntry("500g Mehl")
        XCTAssertEqual(glued.quantity, 500)
        XCTAssertEqual(glued.name, "Mehl")
        XCTAssertEqual(QuickShoppingEntry("3 Eier").quantity, 3)
    }

    func testRecurringRemindersSurviveTheSystemLimit() {
        func item(_ id: String, _ date: Date) -> (date: Date, request: UNNotificationRequest) {
            (date, UNNotificationRequest(identifier: id, content: UNNotificationContent(), trigger: nil))
        }
        let kept = HabitNotificationService.prioritized(
            [item("spät", .now + 200), item("täglich", .distantFuture), item("bald", .now + 100)],
            limit: 2
        )
        XCTAssertEqual(kept.map(\.request.identifier), ["täglich", "bald"])
    }

    // MARK: - Portionen

    /// Ein Faktor für alle Wege (Tagebuch, Favorit, Kochmodus): Stück mit
    /// eingegebenem Gewicht, Portion des Herstellers, sonst die Basiseinheit.
    func testPer100FactorPerUnit() throws {
        let apple = try XCTUnwrap(NutritionFood.localCatalog.first { $0.id == "apple" })
        XCTAssertEqual(apple.unitOptions.map(\.symbol), ["g", "Stück"])
        XCTAssertEqual(apple.unitOptions(pieceWeight: nil).first { $0.id == "piece" }?.baseAmount, 1)

        let typed = apple.unitOptions(pieceWeight: 150)
        XCTAssertEqual(apple.per100Factor(amount: 2, unit: "piece", options: typed), 3, accuracy: 0.0001)
        XCTAssertEqual(apple.per100Factor(amount: 250, unit: "g", options: typed), 2.5, accuracy: 0.0001)
        // Unbekannte Einheit: wie bisher über die Einheiten des Lebensmittels.
        XCTAssertEqual(apple.per100Factor(amount: 1, unit: "piece", options: []), 1.8, accuracy: 0.0001)

        let values = apple.nutrients(scaledBy: 2)
        XCTAssertEqual(values.calories, 104, accuracy: 0.0001)
        XCTAssertEqual(values.sugar, 20.8, accuracy: 0.0001)

        let entry = NutritionEntry.eaten(apple, mealType: .snack, amount: 2, unit: "piece", pieceWeight: 150, factor: 3, date: .now)
        XCTAssertEqual(entry.calories, 156, accuracy: 0.0001)
        XCTAssertEqual(entry.externalFoodID, "apple")
        XCTAssertEqual(entry.pieceWeight, 150)
    }

    func testPortionEntriesScaleProportionallyWhenEdited() {
        let entry = NutritionEntry(
            foodName: "Linsensuppe", mealType: .lunch, amount: 1.5, unit: "portion",
            calories: 570, proteinGrams: 30, carbohydratesGrams: 75, fatGrams: 9
        )
        let food = NutritionFood.from(entry: entry)
        XCTAssertEqual(food.unit, "portion")
        XCTAssertEqual(food.unitOptions.map(\.id), ["portion"])

        for amount in [0.5, 1.5, 3.0] {
            let factor = food.baseAmount(for: amount, unit: "portion") / 100
            XCTAssertEqual(food.caloriesPer100 * factor, 380 * amount, accuracy: 0.001)
            XCTAssertEqual(food.proteinPer100 * factor, 20 * amount, accuracy: 0.001)
        }
    }

    // MARK: - IDs

    func testNewRecordsGetUniqueIDs() {
        let meals = (0 ..< 3).map { _ in NutritionEntry(foodName: "x", mealType: .snack, amount: 1, unit: "g", calories: 1) }
        let water = (0 ..< 3).map { _ in WaterEntry(amount: 250) }
        let weights = (0 ..< 3).map { _ in WeightEntry(weightKilograms: 70) }
        XCTAssertEqual(Set(meals.map(\.id)).count, 3)
        XCTAssertEqual(Set(water.map(\.id)).count, 3)
        XCTAssertEqual(Set(weights.map(\.id)).count, 3)
        XCTAssertNotEqual(UserSettings().id, UserSettings().id)
    }

    func testFoodIdentifiersAreStableAndUniqueAcrossDevices() throws {
        let first = CustomFood(name: "Müsli")
        let second = CustomFood(name: "Müsli")
        XCTAssertNotNil(UUID(uuidString: first.id))
        XCTAssertNotEqual(first.id, second.id)

        // Derselbe Favorit trägt auf jedem Gerät dieselbe ID.
        let favorite = FavoriteFood(food: first.nutritionFood)
        XCTAssertEqual(favorite.id, "custom-\(first.id)")
        XCTAssertEqual(FavoriteFood(food: first.nutritionFood).id, favorite.id)
        XCTAssertNotEqual(FavoriteFood(food: second.nutritionFood).id, favorite.id)
    }
}
