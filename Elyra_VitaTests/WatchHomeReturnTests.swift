import Foundation
import XCTest
@testable import Elyra_Vita

/// Nach längerer Pause beginnt die Uhr-App wieder auf der Startseite (`WatchHomeReturn`).
final class WatchHomeReturnTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testShortBreakKeepsPage() {
        var homeReturn = WatchHomeReturn()
        homeReturn.leave(now: start)

        XCTAssertFalse(homeReturn.come(now: start.addingTimeInterval(WatchHomeReturn.after - 1)))
    }

    func testLongBreakReturnsHome() {
        var homeReturn = WatchHomeReturn()
        homeReturn.leave(now: start)

        XCTAssertTrue(homeReturn.come(now: start.addingTimeInterval(WatchHomeReturn.after)))
    }

    func testBreakFollowsWatchDefaultOfTwoMinutes() {
        XCTAssertEqual(WatchHomeReturn.after, 120)
    }

    /// Erst inaktiv (Arm gesenkt), dann im Hintergrund: Es zählt das erste Verlassen.
    func testCountsFromFirstLeave() {
        var homeReturn = WatchHomeReturn()
        homeReturn.leave(now: start)
        homeReturn.leave(now: start.addingTimeInterval(100))

        XCTAssertTrue(homeReturn.come(now: start.addingTimeInterval(WatchHomeReturn.after)))
    }

    func testComingBackStartsOver() {
        var homeReturn = WatchHomeReturn()
        homeReturn.leave(now: start)
        XCTAssertTrue(homeReturn.come(now: start.addingTimeInterval(WatchHomeReturn.after)))

        // Ohne neues Verlassen kein zweites Zurücksetzen.
        XCTAssertFalse(homeReturn.come(now: start.addingTimeInterval(10 * WatchHomeReturn.after)))
        XCTAssertNil(homeReturn.leftAt)
    }

    func testActiveWithoutLeavingKeepsPage() {
        var homeReturn = WatchHomeReturn()

        XCTAssertFalse(homeReturn.come(now: start))
    }

    /// Geöffnet über eine Komplikation: Deren Seite gilt, auch nach langer Pause.
    func testComplicationWins() {
        var homeReturn = WatchHomeReturn()
        homeReturn.leave(now: start)
        homeReturn.cancel()

        XCTAssertFalse(homeReturn.come(now: start.addingTimeInterval(10 * WatchHomeReturn.after)))
    }
}
