import SwiftData
import XCTest
@testable import Elyra_Vita

// MARK: - FixtureURLProtocol

/// Beantwortet Abfragen ohne Netz und merkt sich die letzte Anfrage.
private final class FixtureURLProtocol: URLProtocol {
    enum Behavior {
        case respond(status: Int, headers: [String: String], body: Data)
        case fail(Error)
        case hang
    }

    nonisolated(unsafe) static var behavior: Behavior = .hang
    nonisolated(unsafe) static var lastRequest: URLRequest?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastRequest = request
        switch Self.behavior {
        case let .respond(status, headers, body):
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        case let .fail(error):
            client?.urlProtocol(self, didFailWithError: error)
        case .hang:
            break
        }
    }

    override func stopLoading() {}

    static var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    static func html(_ body: String, status: Int = 200, contentType: String = "text/html; charset=utf-8") {
        behavior = .respond(status: status, headers: ["Content-Type": contentType], body: Data(body.utf8))
    }
}

// MARK: - NutritionRecipeFixesTests

@MainActor
final class NutritionRecipeFixesTests: XCTestCase {
    override func tearDown() {
        FixtureURLProtocol.behavior = .hang
        FixtureURLProtocol.lastRequest = nil
    }

    private func recipePage(totalTime: String) -> String {
        """
        <html><script type="application/ld+json">{"@type":"Recipe","name":"Test","totalTime":"\(totalTime)"}</script></html>
        """
    }

    private func importRecipe() async throws -> ImportedRecipe {
        try await RecipeImportService(session: FixtureURLProtocol.session)
            .importRecipe(from: "https://example.invalid/rezept")
    }

    // MARK: Fund 4 – Rezept-Favorit

    func testPortionFavoriteStartsWithOnePortion() {
        let food = NutritionFood(
            id: "recipe", name: "Eintopf", brand: "", unit: "portion",
            caloriesPer100: 5000, proteinPer100: 0, carbohydratesPer100: 0, fatPer100: 0
        )
        XCTAssertEqual(food.defaultAmount, 1)
        XCTAssertEqual(food.quickAmounts, [1, 2])
        XCTAssertEqual(food.inputUnit, "portion")
        XCTAssertEqual(food.inputUnitSymbol, "Portion")
    }

    func testGramFavoriteStillStartsWith100() {
        let food = NutritionFood.localCatalog[0]
        XCTAssertEqual(food.defaultAmount, 100)
        XCTAssertEqual(food.quickAmounts, [100, 200])
        XCTAssertEqual(food.inputUnit, "g")
    }

    func testOldPieceFavoriteIsInputInGrams() {
        let food = NutritionFood(
            id: "x", name: "X", brand: "", unit: "piece",
            caloriesPer100: 1, proteinPer100: 0, carbohydratesPer100: 0, fatPer100: 0
        )
        XCTAssertEqual(food.inputUnit, "g")
        XCTAssertEqual(food.defaultAmount, 100)
    }

    // MARK: Fund 5 – Dauer überläuft

    func testHugeDurationDoesNotCrash() async throws {
        FixtureURLProtocol.html(recipePage(totalTime: "P9999999999999999D"))
        let recipe = try await importRecipe()
        XCTAssertLessThanOrEqual(recipe.prepMinutes, RecipeImportService.maxPrepMinutes)
        XCTAssertGreaterThan(recipe.prepMinutes, 0)
    }

    func testHugeHoursAndMinutesAreCapped() async throws {
        FixtureURLProtocol.html(recipePage(totalTime: "PT99999999999999H99999999999999M"))
        let recipe = try await importRecipe()
        XCTAssertLessThanOrEqual(recipe.prepMinutes, RecipeImportService.maxPrepMinutes)
    }

    func testNormalDurationIsUnchanged() async throws {
        FixtureURLProtocol.html(recipePage(totalTime: "P1DT2H30M"))
        let recipe = try await importRecipe()
        XCTAssertEqual(recipe.prepMinutes, 1440 + 150)
    }

    // MARK: Fund 9 – abgebrochene Anfrage

    func testCancelledSearchEndsAsCancellationNotAsUnreachable() async {
        FixtureURLProtocol.behavior = .hang
        let service = OpenFoodFactsService(session: FixtureURLProtocol.session)
        let task = Task { try await service.search("Hafer") }
        try? await Task.sleep(for: .milliseconds(200))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Ein Abbruch wurde erwartet")
        } catch {
            XCTAssertTrue(OpenFoodFactsService.isCancellation(error), "Fehler war: \(error)")
        }
    }

    func testCancelledURLErrorIsRecognizedAsCancellation() async {
        FixtureURLProtocol.behavior = .fail(URLError(.cancelled))
        do {
            _ = try await OpenFoodFactsService(session: FixtureURLProtocol.session).search("Hafer")
            XCTFail("Ein Abbruch wurde erwartet")
        } catch {
            XCTAssertTrue(OpenFoodFactsService.isCancellation(error), "Fehler war: \(error)")
        }
    }

    func testRealNetworkFailureIsStillReported() async {
        FixtureURLProtocol.behavior = .fail(URLError(.notConnectedToInternet))
        do {
            _ = try await OpenFoodFactsService(session: FixtureURLProtocol.session).search("Hafer")
            XCTFail("Ein Fehler wurde erwartet")
        } catch {
            XCTAssertFalse(OpenFoodFactsService.isCancellation(error))
            XCTAssertEqual(error.localizedDescription, OpenFoodFactsError.httpError.localizedDescription)
        }
    }

    // MARK: Fund 10 – Importgrenzen

    func testImportUsesFifteenSecondTimeout() async throws {
        FixtureURLProtocol.html(recipePage(totalTime: "PT10M"))
        _ = try await importRecipe()
        XCTAssertEqual(FixtureURLProtocol.lastRequest?.timeoutInterval, 15)
    }

    func testImportRejectsNonHTMLContent() async {
        FixtureURLProtocol.html(recipePage(totalTime: "PT10M"), contentType: "application/pdf")
        await assertInvalidResponse()
    }

    func testImportRejectsMissingContentType() async {
        FixtureURLProtocol.behavior = .respond(status: 200, headers: [:], body: Data(recipePage(totalTime: "PT10M").utf8))
        await assertInvalidResponse()
    }

    func testImportRejectsRedirectAndErrorStatus() async {
        for status in [301, 304, 404, 500] {
            FixtureURLProtocol.html(recipePage(totalTime: "PT10M"), status: status)
            await assertInvalidResponse()
        }
    }

    func testImportRejectsPagesOverFiveMegabytes() async {
        let padding = String(repeating: "a", count: RecipeImportService.maxResponseBytes + 1)
        FixtureURLProtocol.html(recipePage(totalTime: "PT10M") + padding)
        await assertInvalidResponse()
    }

    func testImportAcceptsPageJustUnderTheLimit() async throws {
        let page = recipePage(totalTime: "PT10M")
        let padding = String(repeating: "a", count: RecipeImportService.maxResponseBytes - page.utf8.count)
        FixtureURLProtocol.html(page + padding)
        let recipe = try await importRecipe()
        XCTAssertEqual(recipe.prepMinutes, 10)
    }

    private func assertInvalidResponse(file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await importRecipe()
            XCTFail("Ein Fehler wurde erwartet", file: file, line: line)
        } catch let error as RecipeImportError {
            XCTAssertEqual(error.localizedDescription, RecipeImportError.invalidResponse.localizedDescription, file: file, line: line)
        } catch {
            XCTFail("Unerwarteter Fehler: \(error)", file: file, line: line)
        }
    }

    // MARK: Fund 11 – Kochen abschließen

    func testFinishingBooksTheRecipeEvenWithScannedProducts() {
        let recipe = Recipe(title: "Suppe", servings: 4)
        recipe.caloriesPerServing = 300
        let scanned = [ScannedCookingProduct(
            food: NutritionFood.localCatalog[0], matchedIngredient: "Apfel"
        )]
        let entries = CookingModeView.completionEntries(recipe: recipe, portions: 2, scannedProducts: scanned)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.source, "recipe")
        XCTAssertEqual(entries.first?.unit, "portion")
        XCTAssertEqual(entries.first?.amount, 2)
        XCTAssertEqual(entries.first?.calories ?? 0, 600, accuracy: 0.001)
    }

    func testFinishingWithoutScannedProductsBooksTheRecipe() {
        let recipe = Recipe(title: "Suppe")
        recipe.caloriesPerServing = 100
        let entries = CookingModeView.completionEntries(recipe: recipe, portions: 1.5, scannedProducts: [])
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.calories ?? 0, 150, accuracy: 0.001)
    }

    // MARK: Fund 25 – Schrittindex

    func testStepIndexIsClamped() {
        XCTAssertEqual(CookingModeView.clampedStep(5, stepCount: 3), 2)
        XCTAssertEqual(CookingModeView.clampedStep(-1, stepCount: 3), 0)
        XCTAssertEqual(CookingModeView.clampedStep(1, stepCount: 3), 1)
        XCTAssertEqual(CookingModeView.clampedStep(4, stepCount: 0), 0)
    }

    // MARK: Fund 26 – Datenbank lässt sich nicht öffnen

    func testUnopenableDatabaseReturnsAnErrorInsteadOfCrashing() throws {
        let blocker = FileManager.default.temporaryDirectory
            .appendingPathComponent("blocker-\(UUID().uuidString)")
        try Data("x".utf8).write(to: blocker)
        defer { try? FileManager.default.removeItem(at: blocker) }

        let result = AppDatabase.makeContainer(storeURL: blocker.appendingPathComponent("store.sqlite"))
        guard case .failure = result else {
            return XCTFail("Ein Fehler wurde erwartet")
        }
    }

    func testDatabaseOpensInMemory() {
        guard case .success = AppDatabase.makeContainer(inMemory: true) else {
            return XCTFail("Die Datenbank sollte sich öffnen lassen")
        }
    }
}
