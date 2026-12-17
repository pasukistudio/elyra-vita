import XCTest
@testable import Elyra_Vita

// MARK: - CacheFixtureProtocol

/// Zählt Netzanfragen und liefert feste Antworten oder einen Netzfehler.
private final class CacheFixtureProtocol: URLProtocol {
    nonisolated(unsafe) static var requestCount = 0
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var offline = false
    nonisolated(unsafe) static var body = ""

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requestCount += 1
        if Self.offline {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func reset() {
        requestCount = 0
        status = 200
        offline = false
        body = #"{"product":{"code":"4000000000000","product_name":"Riegel","brands":"Marke","serving_size":"1 Riegel (45 g)","serving_quantity":45,"nutriments":{"energy-kcal_100g":400,"proteins_100g":5}}}"#
    }

    static var service: OpenFoodFactsService {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CacheFixtureProtocol.self]
        return OpenFoodFactsService(session: URLSession(configuration: configuration))
    }
}

// MARK: - FoodProductCacheTests

@MainActor
final class FoodProductCacheTests: XCTestCase {
    private var directory: URL!
    private var fileURL: URL { directory.appendingPathComponent("cache.json") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        CacheFixtureProtocol.reset()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func food(_ name: String = "Riegel", kcal: Double = 400) -> NutritionFood {
        NutritionFood(
            id: "off-4000000000000", name: name, brand: "Marke", unit: "g",
            caloriesPer100: kcal, proteinPer100: 5, carbohydratesPer100: 0, fatPer100: 0,
            source: "openFoodFacts", barcode: "4000000000000",
            servingAmount: 45, servingLabel: "1 Riegel", unknownNutrients: ["Fett"]
        )
    }

    // MARK: Cache

    func testStoredProductSurvivesRestart() async {
        let first = FoodProductCache(fileURL: fileURL)
        await first.store(food(), for: "4000000000000")

        let second = FoodProductCache(fileURL: fileURL)
        let loaded = await second.food(for: "4000000000000")
        XCTAssertEqual(loaded, food())
        XCTAssertEqual(loaded?.servingAmount, 45)
    }

    func testExpiredEntriesNeedAllowStale() async {
        let clock = LockedClock(start: Date(timeIntervalSince1970: 1_000_000))
        let cache = FoodProductCache(fileURL: fileURL, now: { clock.now })
        await cache.store(food(), for: "4000000000000")

        clock.advance(by: FoodProductCache.freshness - 60)
        let fresh = await cache.food(for: "4000000000000")
        XCTAssertNotNil(fresh)

        clock.advance(by: 120)
        let expired = await cache.food(for: "4000000000000")
        let stale = await cache.food(for: "4000000000000", allowStale: true)
        XCTAssertNil(expired)
        XCTAssertNotNil(stale)
    }

    func testOldestEntriesAreEvictedAtTheLimit() async {
        let clock = LockedClock(start: Date(timeIntervalSince1970: 1_000_000))
        let cache = FoodProductCache(fileURL: fileURL, now: { clock.now })
        for index in 0 ... FoodProductCache.maximumEntries {
            clock.advance(by: 1)
            await cache.store(food("P\(index)"), for: String(format: "%013d", index))
        }
        let count = await cache.count
        let oldest = await cache.food(for: String(format: "%013d", 0))
        let newest = await cache.food(for: String(format: "%013d", FoodProductCache.maximumEntries))
        XCTAssertEqual(count, FoodProductCache.maximumEntries)
        XCTAssertNil(oldest)
        XCTAssertNotNil(newest)
    }

    func testUnreadableFileStartsEmpty() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("kaputt".utf8).write(to: fileURL)
        let cache = FoodProductCache(fileURL: fileURL)
        let count = await cache.count
        XCTAssertEqual(count, 0)
        await cache.store(food(), for: "4000000000000")
        let loaded = await cache.food(for: "4000000000000")
        XCTAssertNotNil(loaded)
    }

    // MARK: Nachschlagen

    func testSecondLookupComesFromCacheWithoutNetwork() async throws {
        let lookup = FoodProductLookup(service: CacheFixtureProtocol.service, cache: FoodProductCache(fileURL: fileURL))

        let first = try await lookup.product(for: "4000000000000")
        XCTAssertEqual(first?.name, "Riegel")
        XCTAssertEqual(CacheFixtureProtocol.requestCount, 1)

        CacheFixtureProtocol.offline = true
        let second = try await lookup.product(for: "4000000000000")
        XCTAssertEqual(second?.name, "Riegel")
        XCTAssertEqual(second?.servingAmount, 45)
        XCTAssertEqual(CacheFixtureProtocol.requestCount, 1, "Offline darf keine neue Anfrage nötig sein")
    }

    func testStaleEntryIsUsedWhenOffline() async throws {
        let clock = LockedClock(start: Date(timeIntervalSince1970: 1_000_000))
        let cache = FoodProductCache(fileURL: fileURL, now: { clock.now })
        await cache.store(food(), for: "4000000000000")
        clock.advance(by: FoodProductCache.freshness + 3600)

        CacheFixtureProtocol.offline = true
        let lookup = FoodProductLookup(service: CacheFixtureProtocol.service, cache: cache)
        let result = try await lookup.product(for: "4000000000000")
        XCTAssertEqual(result?.name, "Riegel")
    }

    func testOfflineWithoutCacheThrows() async {
        CacheFixtureProtocol.offline = true
        let lookup = FoodProductLookup(service: CacheFixtureProtocol.service, cache: FoodProductCache(fileURL: fileURL))
        do {
            _ = try await lookup.product(for: "4000000000000")
            XCTFail("Ohne Netz und ohne Cache muss ein Fehler kommen")
        } catch {
            XCTAssertFalse(OpenFoodFactsService.isCancellation(error))
        }
    }

    func testUnknownAndIncompleteProductsAreNotCached() async throws {
        let cache = FoodProductCache(fileURL: fileURL)
        let lookup = FoodProductLookup(service: CacheFixtureProtocol.service, cache: cache)

        CacheFixtureProtocol.status = 404
        let unknown = try await lookup.product(for: "4000000000000")
        XCTAssertNil(unknown)

        CacheFixtureProtocol.status = 200
        CacheFixtureProtocol.body = #"{"product":{"code":"4000000000000","product_name":"Leer"}}"#
        do {
            _ = try await lookup.product(for: "4000000000000")
            XCTFail("Ohne Nährwerte muss ein Fehler kommen")
        } catch OpenFoodFactsError.missingNutritionData {}

        let count = await cache.count
        XCTAssertEqual(count, 0)
    }

    // MARK: Scanner-Ergebnis

    func testOwnFoodWinsWithoutAnyNetworkRequest() async throws {
        let lookup = FoodProductLookup(service: CacheFixtureProtocol.service, cache: FoodProductCache(fileURL: fileURL))
        let outcome = try await FoodScanOutcome.resolve(
            barcode: "4000000000000", ownFood: food("Eigenes"), lookup: lookup
        )
        XCTAssertEqual(outcome, .food(food("Eigenes")))
        XCTAssertEqual(CacheFixtureProtocol.requestCount, 0)
    }

    func testOutcomesForUnknownAndIncompleteProducts() async throws {
        let lookup = FoodProductLookup(service: CacheFixtureProtocol.service, cache: FoodProductCache(fileURL: fileURL))

        CacheFixtureProtocol.status = 404
        let unknown = try await FoodScanOutcome.resolve(barcode: "4000000000000", ownFood: nil, lookup: lookup)
        XCTAssertEqual(unknown, .unknown(barcode: "4000000000000"))

        CacheFixtureProtocol.status = 200
        CacheFixtureProtocol.body = #"{"product":{"code":"4000000000000","product_name":"Leer","brands":"M"}}"#
        let incomplete = try await FoodScanOutcome.resolve(barcode: "4000000000000", ownFood: nil, lookup: lookup)
        XCTAssertEqual(
            incomplete,
            .incomplete(IncompleteProduct(barcode: "4000000000000", name: "Leer", brand: "M", unit: "g"))
        )
    }

    // MARK: Manuelle Eingabe

    func testManualBarcodeValidation() {
        XCTAssertEqual(BarcodeInput.normalized("4000000000000"), "4000000000000")
        XCTAssertEqual(BarcodeInput.normalized(" 4000 1234 5678 "), "400012345678")
        XCTAssertEqual(BarcodeInput.normalized("12345678"), "12345678")
        XCTAssertNil(BarcodeInput.normalized("1234567"), "zu kurz")
        XCTAssertNil(BarcodeInput.normalized("123456789012345"), "zu lang")
        XCTAssertNil(BarcodeInput.normalized("40000abc00000"), "Buchstaben")
        XCTAssertNil(BarcodeInput.normalized(""))
    }
}

// MARK: - LockedClock

private final class LockedClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(start: Date) { current = start }

    var now: Date {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    func advance(by seconds: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        current = current.addingTimeInterval(seconds)
    }
}
