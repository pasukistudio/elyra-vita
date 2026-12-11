import XCTest
@testable import Elyra_Vita

final class WaterFavoritesTests: XCTestCase {
    private func makeStore() -> UserDefaults {
        let name = "WaterFavoritesTests-\(UUID().uuidString)"
        return UserDefaults(suiteName: name)!
    }

    func testDefaultsWhenNothingStored() {
        XCTAssertEqual(WaterFavorites.load(from: makeStore()), [150, 250, 330, 500])
    }

    func testSaveSortsRemovesDuplicatesAndInvalid() {
        let store = makeStore()
        WaterFavorites.save([500, 330, 330, 5, 1005, 255, 200], to: store)
        XCTAssertEqual(WaterFavorites.load(from: store), [200, 330, 500])
    }

    func testLimitsCount() {
        let store = makeStore()
        WaterFavorites.save([100, 150, 200, 250, 300, 350, 400, 450], to: store)
        XCTAssertEqual(WaterFavorites.load(from: store).count, WaterFavorites.maxCount)
    }

    func testStateCarriesFavorites() throws {
        let state = WatchWaterState(totalMilliliters: 500, day: .now, favorites: [330])
        let info = try WatchWaterMessage.context(for: state)
        XCTAssertEqual(WatchWaterMessage.state(from: info)?.favorites, [330])
    }
}
