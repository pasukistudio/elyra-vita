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

    func testBreakIsOneMinute() {
        XCTAssertEqual(WatchHomeReturn.after, 60)
    }

    /// Für das Bild im Hintergrund: fällig, ohne die Pause zu beenden.
    func testIsDueDoesNotEndBreak() {
        var homeReturn = WatchHomeReturn()
        homeReturn.leave(now: start)

        XCTAssertFalse(homeReturn.isDue(now: start.addingTimeInterval(WatchHomeReturn.after - 1)))
        XCTAssertTrue(homeReturn.isDue(now: start.addingTimeInterval(WatchHomeReturn.after)))
        XCTAssertEqual(homeReturn.leftAt, start)
        // Beim Wiederöffnen gilt die Pause weiter.
        XCTAssertTrue(homeReturn.come(now: start.addingTimeInterval(WatchHomeReturn.after + 5)))
    }

    func testNotDueWithoutLeaving() {
        XCTAssertFalse(WatchHomeReturn().isDue(now: start))
    }

    func testComplicationIsNeverDue() {
        var homeReturn = WatchHomeReturn()
        homeReturn.leave(now: start)
        homeReturn.cancel()

        XCTAssertFalse(homeReturn.isDue(now: start.addingTimeInterval(10 * WatchHomeReturn.after)))
    }

    /// Erst inaktiv (Arm gesenkt), dann im Hintergrund: Es zählt das erste Verlassen.
    func testCountsFromFirstLeave() {
        var homeReturn = WatchHomeReturn()
        homeReturn.leave(now: start)
        homeReturn.leave(now: start.addingTimeInterval(WatchHomeReturn.after - 10))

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
