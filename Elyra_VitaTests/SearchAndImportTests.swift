import XCTest
@testable import Elyra_Vita

// MARK: - RoutedURLProtocol

/// Beantwortet Abfragen nach Adresse, ohne Netz.
private final class RoutedURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URL) -> (Int, String))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let (status, body) = Self.handler?(request.url!) ?? (404, "")
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "text/html; charset=utf-8"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RoutedURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

// MARK: - SearchAndImportTests

@MainActor
final class SearchAndImportTests: XCTestCase {
    override func tearDown() {
        RoutedURLProtocol.handler = nil
    }

    private func product(_ code: String, name: String, kcal: String = "120") -> String {
        """
        {"product":{"code":"\(code)","product_name":"\(name)","quantity":"500 g","nutriments":{"energy-kcal_100g":\(kcal)}}}
        """
    }

    // MARK: Onlinesuche

    func testSearchReturnsNamesFirstAndLoadsNutritionOnSelection() async throws {
        var requestedHosts: [String] = []
        RoutedURLProtocol.handler = { url in
            requestedHosts.append(url.host ?? "")
            if url.host == "search.openfoodfacts.org" {
                return (200, """
                {"hits":[
                {"code":"111","product_name":"Hafer Drink","brands":["xx:alpro"],"quantity":"1 l"},
                {"code":"222","product_name_de":"Haferflocken","brands":"Kölln, Test","quantity":"500g"},
                {"code":"","product_name":"Ohne Nummer"},
                {"code":"333"}]}
                """)
            }
            return (200, self.product("111", name: "Hafer Drink", kcal: "40"))
        }
        let service = OpenFoodFactsService(session: RoutedURLProtocol.session)
        let foods = try await service.search("Hafer")

        XCTAssertEqual(foods.map(\.name), ["Hafer Drink", "Haferflocken"])
        XCTAssertTrue(foods.allSatisfy(\.needsDetails))
        XCTAssertEqual(foods.map(\.unit), ["ml", "g"])
        XCTAssertEqual(foods.map(\.brand), ["Alpro", "Kölln, Test"])
        // Die Suche selbst fragt keine einzelnen Produkte ab.
        XCTAssertEqual(Set(requestedHosts), ["search.openfoodfacts.org"])

        let loaded = try await service.product(for: try XCTUnwrap(foods.first?.barcode))
        XCTAssertEqual(loaded?.caloriesPer100 ?? 0, 40, accuracy: 0.001)
        XCTAssertEqual(loaded?.needsDetails, false)
    }

    func testUnknownBarcodeIsNotTreatedAsAnOutage() async throws {
        RoutedURLProtocol.handler = { _ in (404, #"{"status":"failure","result":{"id":"product_not_found"}}"#) }
        let service = OpenFoodFactsService(session: RoutedURLProtocol.session)
        let food = try await service.product(for: "4056489000000")
        XCTAssertNil(food)

        RoutedURLProtocol.handler = { _ in (503, "") }
        do {
            _ = try await service.product(for: "4056489000000")
            XCTFail("Ein Ausfall muss als Fehler gemeldet werden")
        } catch OpenFoodFactsError.httpError {}
    }

    func testSearchFallsBackToTheOldSearchWhenTheNewOneFails() async throws {
        RoutedURLProtocol.handler = { url in
            if url.host == "search.openfoodfacts.org" {
                return (503, "<html></html>")
            }
            return (200, #"{"products":[{"code":"9","product_name":"Alt","nutriments":{"energy-kcal_100g":50}}]}"#)
        }
        let foods = try await OpenFoodFactsService(session: RoutedURLProtocol.session).search("Hafer")
        XCTAssertEqual(foods.map(\.name), ["Alt"])
    }

    func testSearchReportsAnErrorWhenBothServicesFail() async {
        RoutedURLProtocol.handler = { _ in (503, "") }
        do {
            _ = try await OpenFoodFactsService(session: RoutedURLProtocol.session).search("Hafer")
            XCTFail("Ein Fehler wurde erwartet")
        } catch {
            XCTAssertEqual(error.localizedDescription, OpenFoodFactsError.httpError.localizedDescription)
        }
    }

    func testOneUnreadableProductDoesNotSpoilTheOthers() async throws {
        RoutedURLProtocol.handler = { url in
            if url.host == "search.openfoodfacts.org" {
                return (503, "")
            }
            return (200, """
            {"products":[
            {"code":"1","product_name":"A","nutriments":{"energy-kcal_100g":"7,5"}},
            {"code":"2","product_name":{"kaputt":true},"nutriments":{"energy-kcal_100g":5}},
            {"code":"3","product_name":"C","nutriments":{"energy-kcal_100g":9}}
            ]}
            """)
        }
        let foods = try await OpenFoodFactsService(session: RoutedURLProtocol.session).search("ab")
        XCTAssertEqual(foods.map(\.name), ["A", "C"])
        XCTAssertEqual(foods.first?.caloriesPer100 ?? 0, 7.5, accuracy: 0.001)
    }

    // MARK: Rezeptimport

    private func importRecipe(_ json: String) async throws -> ImportedRecipe {
        RoutedURLProtocol.handler = { _ in
            (200, "<html><script type=\"application/ld+json\">\(json)</script></html>")
        }
        return try await RecipeImportService(session: RoutedURLProtocol.session)
            .importRecipe(from: "https://example.invalid/rezept")
    }

    func testImportDecodesHTMLEntitiesAndLongDurations() async throws {
        let recipe = try await importRecipe(
            #"{"@type":"Recipe","name":"Mac &amp; Cheese &#39;klassisch&#39;","totalTime":"P0DT1H30M","recipeIngredient":[]}"#
        )
        XCTAssertEqual(recipe.title, "Mac & Cheese 'klassisch'")
        XCTAssertEqual(recipe.prepMinutes, 90)
    }

    func testImportKeepsStepsOfSectionedInstructions() async throws {
        let recipe = try await importRecipe("""
        {"@type":"Recipe","name":"Kuchen","recipeInstructions":[
        {"@type":"HowToSection","name":"Teig","itemListElement":[
        {"@type":"HowToStep","text":"Rühren"},{"@type":"HowToStep","text":"Backen"}]},
        {"@type":"HowToStep","text":"Servieren"}]}
        """)
        XCTAssertEqual(recipe.steps, ["Rühren", "Backen", "Servieren"])
    }

    func testImportSeparatesAmountUnitAndName() async throws {
        let recipe = try await importRecipe("""
        {"@type":"Recipe","name":"Test","recipeIngredient":[
        "1 große Zwiebel","200g Mehl","½ TL Salz","1½ EL Öl","2 Eier","1 Prise Pfeffer","Salz nach Geschmack"]}
        """)
        let parsed = recipe.ingredients.map { "\($0.amount)|\($0.unit)|\($0.name)" }
        XCTAssertEqual(parsed, [
            "1||große Zwiebel", "200|g|Mehl", "0.5|TL|Salz", "1.5|EL|Öl", "2||Eier", "1|Prise|Pfeffer", "||Salz nach Geschmack",
        ])
    }
}
