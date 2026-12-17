import XCTest
@testable import Elyra_Vita

// MARK: - BLSFoodCatalogTests

/// Prüft das Einlesen an erfundenen Daten und die gebündelte Datei an Stichproben.
@MainActor
final class BLSFoodCatalogTests: XCTestCase {
    /// Erfundene Werte im Aufbau der erzeugten Datei.
    private let fixture = Data("""
    {"lebensmittel":[
    ["Z000001","Testapfel-Kuchen",0,200,3,30,8,15,2,4,0.5],
    ["Z000002","Testapfel, roh",0,50,0.5,11,0.2,10,2,0,0],
    ["Z000003","Testmöhre roh",0,30,1,null,0,3,null,0,0.1],
    ["Z000004","Testteigwaren eifrei, gekocht",0,150,5,30,1,1,2,0.2,0],
    ["Z000005","Testsaft",1,40,0,9,0,9,0,0,0]
    ]}
    """.utf8)

    private var invented: BLSFoodCatalog {
        BLSFoodCatalog(data: fixture)
    }

    func testMissingValuesStayUnknown() throws {
        let food = try XCTUnwrap(invented.food(withID: "bls-Z000003"))

        XCTAssertEqual(food.unknownNutrients, ["Kohlenhydrate", "Ballaststoffe"])
        XCTAssertEqual(food.source, "bls")
        XCTAssertEqual(food.unit, "g")
        XCTAssertEqual(invented.food(withID: "bls-Z000005")?.unit, "ml")
        XCTAssertNil(invented.food(withID: "bls-unbekannt"))
    }

    func testShorterNamesComeFirstAndSpellingIsTolerated() async {
        let apples = await invented.search("testapfel", limit: 10)
        XCTAssertEqual(apples.map(\.id), ["bls-Z000002", "bls-Z000001"])

        for query in ["testmoehre", "Testmohre", "test möhre", "Tetsmöhre"] {
            let found = await invented.search(query, limit: 10)
            XCTAssertEqual(found.first?.id, "bls-Z000003", query)
        }

        let pasta = await invented.search("testnudeln", limit: 10)
        XCTAssertEqual(pasta.map(\.id), ["bls-Z000004"])
        let nothing = await invented.search("  ", limit: 10)
        XCTAssertTrue(nothing.isEmpty)
    }

    func testExactNameIsFoundForIngredients() {
        XCTAssertEqual(invented.food(named: "Testsaft")?.id, "bls-Z000005")
        XCTAssertNil(invented.food(named: "Test"))
    }

    func testBrokenDataLeavesTheCatalogEmpty() async {
        let catalog = BLSFoodCatalog(data: Data("kaputt".utf8))
        let found = await catalog.search("apfel", limit: 5)

        XCTAssertTrue(found.isEmpty)
        XCTAssertTrue(catalog.browseFoods.isEmpty)
        XCTAssertEqual(catalog.food(withID: "apple")?.name, "Apfel")
    }

    // MARK: Gebündelte Datei

    func testBundledCatalogContainsAllFoods() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "BLSCatalog", withExtension: "json"))
        let index = try BLSIndex(data: Data(contentsOf: url))

        XCTAssertEqual(index.records.count, 7140)
        XCTAssertEqual(Set(index.records.map(\.code)).count, 7140)
    }

    /// Werte aus den Zeilen der Originaldatei, auf 2 Stellen gerundet.
    func testBundledValuesMatchTheSource() throws {
        let expected: [(String, String, [Double])] = [
            ("F110100", "Apfel roh", [58, 0.42, 11.7, 0.5, 10.49, 2.27, 0.2, 0]),
            ("F503100", "Banane roh", [79, 1.32, 15.89, 0.4, 13.89, 2, 0.07, 0]),
            ("C133000", "Hafer Flocken", [348, 13.22, 53.3, 6.65, 0.74, 10.98, 1.34, 0]),
            ("Q611000", "Butter mild gesäuert", [747, 1.19, 0.57, 82.2, 0.57, 0, 52.66, 0.03]),
            ("R111000", "Speisesalz/Siedesalz/Tafelsalz", [0, 0, 0, 0, 0, 0, 0, 95.36]),
        ]
        for (code, name, values) in expected {
            let food = try XCTUnwrap(BLSFoodCatalog.shared.food(withID: "bls-\(code)"), code)
            XCTAssertEqual(food.name, name)
            XCTAssertEqual(
                [food.caloriesPer100, food.proteinPer100, food.carbohydratesPer100, food.fatPer100,
                 food.sugarPer100, food.fiberPer100, food.saturatedFatPer100, food.saltPer100],
                values,
                name
            )
        }
    }

    func testEveryStapleExists() {
        let catalog = BLSFoodCatalog.shared

        XCTAssertEqual(catalog.browseFoods.count, StapleFood.all.count)
        XCTAssertEqual(catalog.ingredientFoods.map(\.name), StapleFood.all.map(\.name))
        XCTAssertEqual(catalog.browseFoods.first?.pieceWeight, 180)
    }

    func testEverydayWordsFindTheStapleFirst() async {
        let expected = [
            ("Apfel", "F110100"), ("Äpfel", "F110100"), ("Banane", "F503100"), ("Ei", "E111100"),
            ("Eier", "E111100"), ("Nudeln", "E401032"), ("Reis", "C352032"), ("Milch", "M111200"),
            ("Joghurt", "M141300"), ("Haferflocken", "C133000"), ("Brötchen", "B511000"),
            ("Haferflokken", "C133000"), ("Haehnchenbrust", "V416100"),
        ]
        for (query, code) in expected {
            let found = await BLSFoodCatalog.shared.search(query, limit: 30)
            XCTAssertEqual(found.first?.id, "bls-\(code)", "\(query): \(found.prefix(3).map(\.name))")
        }
    }

    /// Frühere Einträge sind weiter auflösbar, stehen aber nicht doppelt in der Suche.
    func testFormerEntriesStayResolvable() async {
        for former in NutritionFood.localCatalog {
            XCTAssertEqual(BLSFoodCatalog.shared.food(withID: former.id), former)
            let found = await BLSFoodCatalog.shared.search(former.name, limit: 100)
            XCTAssertFalse(found.contains { $0.id == former.id }, former.name)
        }
    }

    func testRecipeIngredientsUseEverydayNamesAndExactMatches() throws {
        let catalog = BLSFoodCatalog.shared
        let honey = try XCTUnwrap(catalog.food(named: "Honig"))
        let totals = RecipeNutritionCalculator().calculate(
            ingredients: [
                RecipeIngredientValue(amount: "100", unit: "g", name: "Eier"),
                RecipeIngredientValue(amount: "100", unit: "g", name: "Honig"),
                RecipeIngredientValue(amount: "100", unit: "g", name: "Weizenmehl"),
            ],
            foods: catalog.ingredientFoods + [honey],
            servings: 1
        )

        XCTAssertEqual(totals.recognizedIngredients, 2)
        XCTAssertEqual(totals.unrecognizedIngredients, 1)
    }

    /// Jede Taste darf höchstens kurz rechnen; die Grenze ist großzügig für den Debug-Build.
    func testSearchStaysFast() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "BLSCatalog", withExtension: "json"))
        let data = try Data(contentsOf: url)
        let clock = ContinuousClock()

        var index: BLSIndex?
        let loading = try clock.measure { index = try BLSIndex(data: data) }
        let loaded = try XCTUnwrap(index)
        print("BLS-Messung Einlesen: \(loading)")

        for query in ["a", "ap", "apfel", "hafer flocken", "vollkornbrot", "haferflokken", "xqzwvk", "jogurt natur"] {
            var count = 0
            let duration = clock.measure { count = loaded.search(query, limit: 30).count }
            print("BLS-Messung „\(query)“: \(duration), \(count) Treffer")
            XCTAssertLessThan(duration, .seconds(2), query)
        }
    }

    /// Der Stern im Tagebuch vergleicht nur die ID. Sie muss mit der des
    /// aufgelösten Lebensmittels übereinstimmen, ohne den Katalog zu lesen.
    func testFavoriteIDMatchesResolvedFoodWithoutCatalog() throws {
        let catalogEntry = NutritionEntry(
            foodName: "Testapfel, roh", mealType: .snack, amount: 100, unit: "g",
            calories: 50, source: "bls", externalFoodID: "bls-Z000002"
        )
        let resolved = try XCTUnwrap(invented.food(withID: catalogEntry.externalFoodID))
        XCTAssertEqual(NutritionFood.id(for: catalogEntry), resolved.id)

        let custom = CustomFood(name: "Eigenes", unit: "g", caloriesPer100: 100)
        let customEntry = NutritionEntry(
            foodName: "Eigenes", mealType: .snack, amount: 100, unit: "g",
            calories: 100, externalFoodID: custom.nutritionFood.id
        )
        XCTAssertEqual(NutritionFood.id(for: customEntry), custom.nutritionFood.id)

        let oldEntry = NutritionEntry(foodName: "Alt", mealType: .snack, amount: 1, unit: "g", calories: 10)
        XCTAssertEqual(NutritionFood.id(for: oldEntry), NutritionFood.from(entry: oldEntry).id)
    }
}
