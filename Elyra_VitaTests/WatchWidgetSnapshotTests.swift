import Foundation
import XCTest
@testable import Elyra_Vita

final class WatchWidgetSnapshotTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private let calendar = Calendar.current
    private var today: Date { calendar.startOfDay(for: .now) }
    private var tomorrow: Date { calendar.date(byAdding: .day, value: 1, to: today)! }

    override func setUp() {
        super.setUp()
        suite = "WatchWidgetSnapshotTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testNothingLoadedYet() {
        let snapshot = WatchWidgetStorage.load(from: defaults)
        XCTAssertNil(snapshot.water(on: .now))
        XCTAssertNil(snapshot.habits(on: .now))
    }

    func testWaterFromAnotherDayCountsZeroButKeepsGoal() {
        let snapshot = WatchWidgetSnapshot(water: .init(day: today, totalMilliliters: 900, goalMilliliters: 2500))
        XCTAssertEqual(snapshot.water(on: .now)?.totalMilliliters, 900)
        XCTAssertEqual(snapshot.water(on: tomorrow)?.totalMilliliters, 0)
        XCTAssertEqual(snapshot.water(on: tomorrow)?.goalMilliliters, 2500)
    }

    func testHabitsFromAnotherDayAreNotLoaded() {
        let snapshot = WatchWidgetSnapshot(habits: .init(day: today, items: [
            .init(name: "Lesen", isDone: true), .init(name: "Dehnen", isDone: false),
        ]))
        XCTAssertEqual(snapshot.habits(on: .now)?.doneCount, 1)
        XCTAssertEqual(snapshot.habits(on: .now)?.openNames, ["Dehnen"])
        XCTAssertNil(snapshot.habits(on: tomorrow))
    }

    func testUpdateReportsOnlyRealChangesAndKeepsOtherPart() {
        let water = WatchWidgetSnapshot.Water(day: today, totalMilliliters: 250, goalMilliliters: nil)
        XCTAssertTrue(WatchWidgetStorage.update(in: defaults) { $0.water = water })
        XCTAssertFalse(WatchWidgetStorage.update(in: defaults) { $0.water = water })
        XCTAssertTrue(WatchWidgetStorage.update(in: defaults) { $0.habits = .init(day: today, items: []) })
        XCTAssertEqual(WatchWidgetStorage.load(from: defaults).water, water)
    }

    func testRouteURLRoundTrip() {
        for route in WatchRoute.allCases {
            XCTAssertEqual(WatchRoute(url: route.url), route)
        }
        XCTAssertNil(WatchRoute(url: URL(string: "https://wasser")!))
        XCTAssertNil(WatchRoute(url: URL(string: "elyravita-watch://unbekannt")!))
    }
}
