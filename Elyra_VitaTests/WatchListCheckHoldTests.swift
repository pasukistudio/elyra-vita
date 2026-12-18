import Foundation
import XCTest
@testable import Elyra_Vita

/// Abgehakte Zeilen der Uhr bleiben kurz an ihrem Platz (`WatchCheckHold`).
final class WatchListCheckHoldTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let duration = WatchCheckHold<Int>.duration

    private struct Row: Equatable {
        var id = UUID()
        var name: String
        var isDone = false
    }

    func testHeldRowStaysUntilTimeIsUp() {
        var hold = WatchCheckHold<Int>()
        let id = UUID()
        hold.hold(id, at: 0, now: start)

        XCTAssertEqual(hold.place(of: id), 0)
        XCTAssertFalse(hold.expire(now: start.addingTimeInterval(duration - 0.1)))
        XCTAssertEqual(hold.place(of: id), 0)
        XCTAssertTrue(hold.expire(now: start.addingTimeInterval(duration)))
        XCTAssertNil(hold.place(of: id))
        XCTAssertNil(hold.until)
        XCTAssertTrue(hold.isEmpty)
    }

    func testDurationIsShortButLeavesTimeToUndo() {
        XCTAssertGreaterThanOrEqual(duration, 1)
        XCTAssertLessThanOrEqual(duration, 3)
    }

    func testUndoReleasesOnlyThatRowAndKeepsTheOthersTime() {
        var hold = WatchCheckHold<Int>()
        let first = UUID(), second = UUID()
        hold.hold(first, at: 0, now: start)
        hold.hold(second, at: 1, now: start.addingTimeInterval(1))
        let until = hold.until

        hold.release(first)

        XCTAssertNil(hold.place(of: first))
        XCTAssertEqual(hold.place(of: second), 1)
        XCTAssertEqual(hold.until, until)
        hold.release(second)
        XCTAssertNil(hold.until)
    }

    func testEveryNewCheckExtendsTheTimeForAllRows() {
        var hold = WatchCheckHold<Int>()
        let first = UUID(), second = UUID()
        hold.hold(first, at: 0, now: start)
        hold.hold(second, at: 3, now: start.addingTimeInterval(1.5))

        // Die erste Zeile wäre allein schon weitergerückt, wartet aber auf die zweite.
        XCTAssertFalse(hold.expire(now: start.addingTimeInterval(duration)))
        XCTAssertEqual(hold.place(of: first), 0)
        XCTAssertTrue(hold.expire(now: start.addingTimeInterval(1.5 + duration)))
        XCTAssertNil(hold.place(of: first))
        XCTAssertNil(hold.place(of: second))
    }

    func testHoldingAgainKeepsTheOriginalPlace() {
        var hold = WatchCheckHold<Int>()
        let id = UUID()
        hold.hold(id, at: 2, now: start)
        hold.hold(id, at: 7, now: start.addingTimeInterval(1))

        XCTAssertEqual(hold.place(of: id), 2)
        XCTAssertEqual(hold.until, start.addingTimeInterval(1 + duration))
    }

    func testLeavingTheViewEndsTheWaitAtOnce() {
        var hold = WatchCheckHold<Int>()
        hold.hold(UUID(), at: 0, now: start)
        hold.hold(UUID(), at: 1, now: start)

        hold.releaseAll()

        XCTAssertTrue(hold.isEmpty)
        XCTAssertNil(hold.until)
        XCTAssertFalse(hold.expire(now: start.addingTimeInterval(duration)))
    }

    func testRowsWaitingForThePhoneStayAndGetNewTime() {
        var hold = WatchCheckHold<Int>()
        let waiting = UUID(), confirmed = UUID()
        hold.hold(waiting, at: 0, now: start)
        hold.hold(confirmed, at: 1, now: start)
        let later = start.addingTimeInterval(duration)

        XCTAssertTrue(hold.expire(now: later, keeping: [waiting]))

        XCTAssertEqual(hold.place(of: waiting), 0)
        XCTAssertNil(hold.place(of: confirmed))
        XCTAssertEqual(hold.until, later.addingTimeInterval(duration))
        // Das iPhone bestätigt: Die Zeit beginnt neu, danach rückt sie weiter.
        let reply = later.addingTimeInterval(0.5)
        hold.extend(now: reply)
        XCTAssertFalse(hold.expire(now: reply.addingTimeInterval(duration - 0.1)))
        XCTAssertTrue(hold.expire(now: reply.addingTimeInterval(duration)))
        XCTAssertTrue(hold.isEmpty)
    }

    func testExtendWithoutHeldRowsStartsNoTime() {
        var hold = WatchCheckHold<Int>()
        hold.extend(now: start)
        XCTAssertNil(hold.until)
    }

    func testPlacedOnlyWhileTheRowIsStillDone() {
        var hold = WatchCheckHold<String>()
        let id = UUID()
        hold.hold(id, at: "Jetzt dran", now: start)

        XCTAssertEqual(hold.placed("Erledigt", id: id, isDone: true) { _, place in place }, "Jetzt dran")
        // Das iPhone hat den Haken inzwischen zurückgenommen: wieder der aktuelle Stand.
        XCTAssertEqual(hold.placed("Später", id: id, isDone: false) { _, place in place }, "Später")
        XCTAssertEqual(hold.placed("Erledigt", id: UUID(), isDone: true) { _, place in place }, "Erledigt")
    }

    func testArrangedKeepsHeldRowsAtTheirOldPlace() {
        var hold = WatchCheckHold<Int>()
        let milk = Row(name: "Milch"), oats = Row(name: "Haferflocken"), bread = Row(name: "Brot")
        let apples = Row(name: "Äpfel", isDone: true)
        // Milch und Brot schnell nacheinander abgehakt; der Stand sortiert sie ans Ende.
        hold.hold(milk.id, at: 0, now: start)
        hold.hold(bread.id, at: 2, now: start)
        var doneMilk = milk, doneBread = bread
        doneMilk.isDone = true
        doneBread.isDone = true
        let rows = [oats, apples, doneMilk, doneBread]

        let arranged = hold.arranged(rows, id: \.id, isDone: \.isDone) { $0 }
        XCTAssertEqual(arranged.map(\.name), ["Milch", "Haferflocken", "Brot", "Äpfel"])

        hold.expire(now: start.addingTimeInterval(duration))
        let after = hold.arranged(rows, id: \.id, isDone: \.isDone) { $0 }
        XCTAssertEqual(after.map(\.name), ["Haferflocken", "Äpfel", "Milch", "Brot"])
    }

    func testArrangedIgnoresHeldRowsThatAreOpenAgain() {
        var hold = WatchCheckHold<Int>()
        let milk = Row(name: "Milch"), oats = Row(name: "Haferflocken")
        hold.hold(oats.id, at: 1, now: start)

        // Zurückgenommen (hier oder vom iPhone): steht als offene Zeile, nicht doppelt.
        let arranged = hold.arranged([milk, oats], id: \.id, isDone: \.isDone) { $0 }
        XCTAssertEqual(arranged.map(\.name), ["Milch", "Haferflocken"])
    }

    func testArrangedClampsAPlaceBeyondTheEnd() {
        var hold = WatchCheckHold<Int>()
        var only = Row(name: "Milch")
        hold.hold(only.id, at: 5, now: start)
        only.isDone = true

        XCTAssertEqual(hold.arranged([only], id: \.id, isDone: \.isDone) { $0 }.map(\.name), ["Milch"])
    }
}

extension WatchListCheckHoldTests {
    func testTapsRightAfterMovingAreIgnored() {
        var hold = WatchCheckHold<Int>()
        XCTAssertTrue(hold.acceptsTap(now: start))
        hold.hold(UUID(), at: 0, now: start)
        XCTAssertTrue(hold.acceptsTap(now: start.addingTimeInterval(1)))

        let moved = start.addingTimeInterval(duration)
        hold.expire(now: moved)

        XCTAssertFalse(hold.acceptsTap(now: moved.addingTimeInterval(0.2)))
        XCTAssertTrue(hold.acceptsTap(now: moved.addingTimeInterval(WatchCheckHold<Int>.settleTime)))
    }

    func testNothingMovedKeepsTapsOn() {
        var hold = WatchCheckHold<Int>()
        let id = UUID()
        hold.hold(id, at: 0, now: start)
        hold.release(id)
        // Zurückgenommen, die Zeile stand schon an ihrem Platz: keine Sperre.
        XCTAssertFalse(hold.expire(now: start.addingTimeInterval(duration)))
        XCTAssertTrue(hold.acceptsTap(now: start.addingTimeInterval(duration)))
    }
}
