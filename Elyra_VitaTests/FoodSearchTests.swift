import XCTest
@testable import Elyra_Vita

// MARK: - FoodSearchTests

final class FoodSearchTests: XCTestCase {
    private func food(
        _ id: String,
        _ name: String,
        brand: String = "",
        source: String = "local",
        barcode: String? = nil
    ) -> NutritionFood {
        NutritionFood(
            id: id, name: name, brand: brand, unit: "g",
            caloriesPer100: 100, proteinPer100: 0, carbohydratesPer100: 0, fatPer100: 0,
            source: source, barcode: barcode
        )
    }

    private func matches(_ query: String, _ name: String, brand: String = "") -> Bool {
        FoodSearch.score(query: query, name: name, brand: brand) != nil
    }

    // MARK: Schreibweisen

    func testUmlautsAndTranscriptionsMatchBothWays() {
        XCTAssertTrue(matches("Muesli", "Müsli"))
        XCTAssertTrue(matches("Müsli", "Muesli"))
        XCTAssertTrue(matches("musli", "Müsli"))
        XCTAssertTrue(matches("haehnchen", "Hähnchenbrust"))
        XCTAssertTrue(matches("BRÖTCHEN", "Weizenbrötchen"))
        XCTAssertTrue(matches("weiss", "Weißbrot"))
        XCTAssertTrue(matches("Weiß", "Weissbrot"))
    }

    func testDecomposedUmlautMatches() {
        XCTAssertTrue(matches("Mu\u{0308}sli", "Muesli"))
    }

    // MARK: Wortteile

    func testPrefixAndWordParts() {
        XCTAssertTrue(matches("haferflock", "Haferflocken"))
        XCTAssertTrue(matches("flocken", "Haferflocken"))
        XCTAssertTrue(matches("Haferflocken", "Haferflock"))
        XCTAssertTrue(matches("hafer flocken", "Haferflocken"))
        XCTAssertTrue(matches("haferflocken", "Hafer Flocken"))
        XCTAssertTrue(matches("joghurt natur", "Naturjoghurt"))
        XCTAssertTrue(matches("reis gekocht", "Reis, gekocht"))
    }

    func testPluralsMatch() {
        XCTAssertTrue(matches("Eier", "Ei"))
        XCTAssertTrue(matches("Bananen", "Banane"))
        XCTAssertTrue(matches("Äpfel", "Apfel"))
    }

    // MARK: Tippfehler

    func testSmallTyposMatch() {
        XCTAssertTrue(matches("Bananne", "Banane"))
        XCTAssertTrue(matches("Bnaane", "Banane"))
        XCTAssertTrue(matches("Haferflokcen", "Haferflocken"))
        XCTAssertTrue(matches("jogurt", "Naturjoghurt"))
    }

    func testUnrelatedWordsDoNotMatch() {
        XCTAssertFalse(matches("ei", "Reis, gekocht"))
        XCTAssertFalse(matches("Eis", "Ei"))
        XCTAssertFalse(matches("Brot", "Banane"))
        XCTAssertFalse(matches("Apfel", "Kartoffel"))
        XCTAssertFalse(matches("Milch", "Reis"))
        XCTAssertFalse(matches("Apfel Saft", "Apfel"), "Jedes Wort muss passen")
        XCTAssertFalse(matches("  ", "Apfel"))
    }

    func testBrandCountsButLessThanName() {
        XCTAssertTrue(matches("alpro", "Sojadrink", brand: "Alpro"))
        XCTAssertTrue(matches("alpro soja", "Sojadrink", brand: "Alpro"))
        let inName = FoodSearch.score(query: "alpro", name: "Alpro Drink")
        let inBrand = FoodSearch.score(query: "alpro", name: "Drink", brand: "Alpro")
        XCTAssertGreaterThan(inName ?? 0, inBrand ?? 0)
    }

    func testBestMatchComesFirstAndEmptyQueryKeepsOrder() {
        let foods = [food("1", "Buttermilch"), food("2", "Milchreis"), food("3", "Milch")]
        XCTAssertEqual(FoodSearch.ranked(foods, query: "milch").map(\.id), ["3", "2", "1"])
        XCTAssertEqual(FoodSearch.ranked(foods, query: " ").map(\.id), ["1", "2", "3"])
    }

    // MARK: Rangfolge der Quellen

    func testSourcesKeepFixedOrder() {
        let results = FoodSearchResults.merge(
            query: "haferflock",
            own: [food("custom-1", "Meine Haferflockenmischung", source: "custom")],
            cached: [food("off-2", "Haferflocken", source: "openFoodFacts", barcode: "2")],
            catalog: StarterFoodCatalog(),
            remote: [food("off-3", "Haferflocken zart", source: "openFoodFacts", barcode: "3")]
        )
        XCTAssertEqual(results.map(\.id), ["custom-1", "off-2", "oatmeal", "off-3"])
    }

    func testSameProductAppearsOnlyOnce() {
        let cached = food("off-2", "Haferdrink", source: "openFoodFacts", barcode: "2")
        let remote = food("off-2", "Haferdrink", source: "openFoodFacts", barcode: "2")
        let results = FoodSearchResults.merge(
            query: "hafer", own: [], cached: [cached], catalog: StarterFoodCatalog(), remote: [remote]
        )
        XCTAssertEqual(results.filter { $0.barcode == "2" }.count, 1)
    }

    func testOwnFoodReplacesProductWithSameBarcode() {
        let results = FoodSearchResults.merge(
            query: "drink",
            own: [food("custom-1", "Mein Frühstück", source: "custom", barcode: "2")],
            cached: [food("off-2", "Haferdrink", source: "openFoodFacts", barcode: "2")],
            catalog: StarterFoodCatalog(),
            remote: [food("off-2", "Haferdrink", source: "openFoodFacts", barcode: "2")]
        )
        XCTAssertTrue(results.isEmpty)
    }

    func testCacheHitsAreLimited() {
        let cached = (1 ... 25).map {
            food("off-\($0)", "Riegel \($0)", source: "openFoodFacts", barcode: "\($0)")
        }
        let results = FoodSearchResults.merge(
            query: "riegel", own: [], cached: cached, catalog: StarterFoodCatalog(), remote: []
        )
        XCTAssertEqual(results.count, FoodSearchResults.cacheLimit)
    }

    func testCacheListsStoredProductsNewestFirst() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = FoodProductCache(fileURL: directory.appendingPathComponent("cache.json"))
        await cache.store(food("off-1", "Alt"), for: "1")
        await cache.store(food("off-2", "Neu"), for: "2")

        let names = await cache.allFoods().map(\.name)

        XCTAssertEqual(names, ["Neu", "Alt"])
    }

    // MARK: Katalog und Herkunft

    func testStarterCatalogFindsAndResolves() {
        let catalog = StarterFoodCatalog()
        XCTAssertEqual(catalog.browseFoods.count, 10)
        XCTAssertEqual(catalog.food(withID: "oatmeal")?.name, "Haferflocken")
        XCTAssertNil(catalog.food(withID: "unbekannt"))
        XCTAssertEqual(catalog.search("haehnchen", limit: 5).map(\.id), ["chicken-breast"])
    }

    func testOriginLabels() {
        let catalog = StarterFoodCatalog()
        func title(_ food: NutritionFood) -> String? {
            FoodOrigin(food: food, catalog: catalog)?.title
        }
        XCTAssertEqual(title(food("custom-1", "A", source: "custom")), "Eigenes")
        XCTAssertEqual(title(food("oatmeal", "Haferflocken")), "Grundnahrungsmittel")
        XCTAssertEqual(title(food("bls-Z1", "A", source: "bls")), "Grundnahrungsmittel")
        XCTAssertEqual(title(food("off-1", "A", source: "openFoodFacts")), "Open Food Facts")
        XCTAssertEqual(title(food("r", "A", source: "recipe")), "Rezept")
        XCTAssertNil(title(food("entry-alt", "A")), "Alte Einträge ohne Quelle bleiben ohne Etikett")
    }
}
