import XCTest
@testable import Elyra_Vita

// MARK: - FixtureProtocol

/// Liefert feste Antworten, ohne Netz.
private final class QualityFixtureProtocol: URLProtocol {
    nonisolated(unsafe) static var body = ""

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static var service: OpenFoodFactsService {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [QualityFixtureProtocol.self]
        return OpenFoodFactsService(session: URLSession(configuration: configuration))
    }
}

// MARK: - OpenFoodFactsDataQualityTests

@MainActor
final class OpenFoodFactsDataQualityTests: XCTestCase {
    private func load(_ product: String) async throws -> NutritionFood? {
        QualityFixtureProtocol.body = #"{"status":"success","product":\#(product)}"#
        return try await QualityFixtureProtocol.service.product(for: "4000000000000")
    }

    // MARK: Energie

    func testKilojouleOnlyIsConvertedToKilocalories() async throws {
        let food = try await load("""
        {"code":"4000000000000","product_name":"Riegel",
         "nutriments":{"energy-kj_100g":1500,"proteins_100g":10,"carbohydrates_100g":50,"fat_100g":20}}
        """)
        XCTAssertEqual(try XCTUnwrap(food).caloriesPer100, 358.5, accuracy: 0.1)
    }

    func testLegacyEnergyFieldCountsAsKilojoules() async throws {
        let food = try await load("""
        {"code":"4000000000000","product_name":"Riegel","nutriments":{"energy_100g":"1046"}}
        """)
        XCTAssertEqual(try XCTUnwrap(food).caloriesPer100, 250, accuracy: 0.1)
    }

    func testKilocaloriesWinOverKilojoules() async throws {
        let food = try await load("""
        {"code":"4000000000000","product_name":"Riegel",
         "nutriments":{"energy-kcal_100g":400,"energy-kj_100g":1000}}
        """)
        XCTAssertEqual(try XCTUnwrap(food).caloriesPer100, 400)
    }

    func testZeroKilocaloriesWithClearKilojoulesIsTreatedAsMaintenanceError() async throws {
        let food = try await load("""
        {"code":"4000000000000","product_name":"Riegel",
         "nutriments":{"energy-kcal_100g":0,"energy-kj_100g":1000}}
        """)
        XCTAssertEqual(try XCTUnwrap(food).caloriesPer100, 239, accuracy: 0.5)
    }

    func testWaterWithZeroEnergyStaysZero() async throws {
        let food = try await load("""
        {"code":"4000000000000","product_name":"Mineralwasser","quantity":"1 l",
         "nutriments":{"energy-kcal_100ml":0,"energy-kj_100ml":0}}
        """)
        let water = try XCTUnwrap(food)
        XCTAssertEqual(water.caloriesPer100, 0)
        XCTAssertEqual(water.unit, "ml")
    }

    // MARK: Fehlende Werte

    func testMissingMacrosAreReportedAsUnknownInsteadOfSilentZero() async throws {
        let food = try await load("""
        {"code":"4000000000000","product_name":"Riegel",
         "nutriments":{"energy-kcal_100g":300,"proteins_100g":5,"fat_100g":0}}
        """)
        let loaded = try XCTUnwrap(food)
        XCTAssertEqual(loaded.proteinPer100, 5)
        XCTAssertEqual(loaded.carbohydratesPer100, 0)
        XCTAssertEqual(
            loaded.unknownNutrients,
            ["Kohlenhydrate", "Zucker", "Ballaststoffe", "Gesättigte Fettsäuren", "Salz"]
        )
        XCTAssertFalse(loaded.unknownNutrients.contains("Fett"), "Ein echter Wert 0 ist nicht unbekannt")
    }

    func testSaltIsDerivedFromSodium() async throws {
        let food = try await load("""
        {"code":"4000000000000","product_name":"Riegel",
         "nutriments":{"energy-kcal_100g":300,"sodium_100g":0.4}}
        """)
        let loaded = try XCTUnwrap(food)
        XCTAssertEqual(loaded.saltPer100, 1, accuracy: 0.001)
        XCTAssertFalse(loaded.unknownNutrients.contains("Salz"))
    }

    func testMacrosWithoutCaloriesAreNotEnough() async throws {
        do {
            _ = try await load("""
            {"code":"4000000000000","product_name":"Riegel","brands":"Marke",
             "nutriments":{"proteins_100g":10,"fat_100g":5}}
            """)
            XCTFail("Ohne Kalorien muss ein Fehler kommen")
        } catch OpenFoodFactsError.missingNutritionData(let product) {
            XCTAssertEqual(product, IncompleteProduct(barcode: "4000000000000", name: "Riegel", brand: "Marke", unit: "g"))
        }
    }

    // MARK: Ohne Nährwerte

    func testProductWithoutNutrimentsOffersPrefilledCreation() async throws {
        do {
            _ = try await load("""
            {"code":"4000000000000","product_name":"Hafer Drink","product_name_de":"Hafer Drink DE",
             "brands":"Alpro","quantity":"1 l"}
            """)
            XCTFail("Ein Produkt ohne Nährwerte muss einen Fehler mit Vorbefüllung liefern")
        } catch OpenFoodFactsError.missingNutritionData(let product) {
            XCTAssertEqual(product.barcode, "4000000000000")
            XCTAssertEqual(product.name, "Hafer Drink DE")
            XCTAssertEqual(product.brand, "Alpro")
            XCTAssertEqual(product.unit, "ml")
        }
    }

    // MARK: Portionen

    func testServingFieldsProvideAPortionOption() async throws {
        let food = try await load("""
        {"code":"4000000000000","product_name":"Riegel","quantity":"180 g",
         "serving_size":"1 Riegel (45 g)","serving_quantity":"45","product_quantity":180,
         "nutriments":{"energy-kcal_100g":400}}
        """)
        let loaded = try XCTUnwrap(food)
        XCTAssertEqual(loaded.servingAmount, 45)
        XCTAssertEqual(loaded.servingLabel, "1 Riegel")
        XCTAssertEqual(loaded.packageAmount, 180)

        let option = try XCTUnwrap(loaded.unitOptions.first { $0.id == "serving" })
        XCTAssertEqual(option.baseAmount, 45)
        XCTAssertEqual(option.symbol, "Portion (1 Riegel, 45 g)")
        XCTAssertEqual(loaded.baseAmount(for: 2, unit: "serving"), 90)
    }

    func testServingIsReadFromTextWhenQuantityIsMissing() async throws {
        let drink = try await load("""
        {"code":"4000000000000","product_name":"Saft","quantity":"1 l","serving_size":"250 ml",
         "nutriments":{"energy-kcal_100ml":45}}
        """)
        let loaded = try XCTUnwrap(drink)
        XCTAssertEqual(loaded.servingAmount, 250)
        XCTAssertEqual(loaded.servingLabel, "")
        XCTAssertEqual(loaded.unitOptions.first { $0.id == "serving" }?.symbol, "Portion (250 ml)")
    }

    func testProductWithoutServingOffersNoPortion() async throws {
        let food = try await load("""
        {"code":"4000000000000","product_name":"Riegel","nutriments":{"energy-kcal_100g":400}}
        """)
        let loaded = try XCTUnwrap(food)
        XCTAssertNil(loaded.servingAmount)
        XCTAssertNil(loaded.unitOptions.first { $0.id == "serving" })
    }

    func testServingParserUnits() {
        XCTAssertEqual(ServingParser.amount(in: "0,25 l"), 250)
        XCTAssertEqual(ServingParser.amount(in: "33 cl"), 330)
        XCTAssertEqual(ServingParser.amount(in: "30g"), 30)
        XCTAssertNil(ServingParser.amount(in: "1 Scheibe"))
        XCTAssertNil(ServingParser.serving(size: "1 Scheibe", quantity: nil))
        XCTAssertEqual(ServingParser.serving(size: "1 Scheibe", quantity: 25)?.amount, 25)
    }
}
