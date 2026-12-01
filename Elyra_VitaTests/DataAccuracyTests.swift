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
}
