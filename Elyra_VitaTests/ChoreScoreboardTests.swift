import SwiftData
import XCTest
@testable import Elyra_Vita

@MainActor
final class ChoreScoreboardTests: XCTestCase {
    private let anna = UUID(), ben = UUID(), carl = UUID()

    private func done(_ user: UUID?, _ day: String, points: Int = 1) -> TaskCompletion {
        let completion = TaskCompletion(householdID: UUID(), listID: UUID(), taskID: UUID())
        completion.userID = user
        completion.doneOn = day
        completion.points = points
        return completion
    }

    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    func testPointsRankingAndMonthBoundaries() {
        let completions = [
            done(anna, "2026-11-30", points: 5),
            done(anna, "2026-12-01", points: 2),
            done(ben, "2026-12-31", points: 3),
            done(ben, "2026-12-15", points: 1),
            done(anna, "2027-01-01", points: 5),
        ]
        let month = ChoreScoreboard.month("2026-12", completions: completions, members: [anna, ben])
        XCTAssertEqual(month.standings.map(\.userID), [ben, anna])
        XCTAssertEqual(month.standings.map(\.points), [4, 2])
        XCTAssertEqual(month.standings.map(\.count), [2, 1])
        XCTAssertEqual(month.standings.map(\.rank), [1, 2])
        XCTAssertEqual(month.winners.map(\.userID), [ben])
    }

    func testMonthKeyFollowsDeviceCalendar() {
        // 31.12. 23:30 UTC ist in Berlin schon Januar.
        let date = ISO8601DateFormatter().date(from: "2026-12-31T23:30:00Z")!
        XCTAssertEqual(ChoreScoreboard.monthKey(for: date, calendar: berlin), "2027-01")
        XCTAssertNil(ChoreScoreboard.monthKey(ofDay: ""))
        XCTAssertNil(ChoreScoreboard.monthKey(ofDay: "2026-13-01"))
    }

    func testTieMakesBothWinners() {
        let completions = [done(anna, "2026-12-02", points: 3), done(ben, "2026-12-03", points: 3)]
        let month = ChoreScoreboard.month("2026-12", completions: completions, members: [anna, ben, carl])
        XCTAssertEqual(month.winners.map(\.userID), [anna, ben])
        XCTAssertEqual(month.standings.map(\.rank), [1, 1, 3])
    }

    func testMembersWithoutPointsAndEmptyMonth() {
        let month = ChoreScoreboard.month("2026-12", completions: [], members: [anna, ben])
        XCTAssertEqual(month.standings.map(\.points), [0, 0])
        XCTAssertTrue(month.winners.isEmpty)
        XCTAssertFalse(month.hasActivity)
    }

    func testUndoneCompletionNoLongerCounts() throws {
        let container = try TestStore.inMemory()
        let context = container.mainContext
        let kept = done(anna, "2026-12-02", points: 1)
        let undone = done(ben, "2026-12-03", points: 5)
        context.insert(kept)
        context.insert(undone)
        try context.save()
        // So entfernt der Abgleich (und das Zurücknehmen) einen gelöschten Haken.
        context.delete(undone)
        try context.save()
        let stored = try context.fetch(FetchDescriptor<TaskCompletion>())
        let month = ChoreScoreboard.month("2026-12", completions: stored, members: [anna, ben])
        XCTAssertEqual(month.winners.map(\.userID), [anna])
        XCTAssertEqual(month.standings.first { $0.userID == ben }?.points, 0)
    }

    func testFormerMemberIsGroupedAndNeverWins() {
        let completions = [
            done(nil, "2026-12-02", points: 5), done(nil, "2026-12-04", points: 4),
            done(anna, "2026-12-03", points: 2),
        ]
        let month = ChoreScoreboard.month("2026-12", completions: completions, members: [anna, ben])
        XCTAssertEqual(month.standings.map(\.userID), [nil, anna, ben])
        XCTAssertEqual(month.standings.first?.points, 9)
        XCTAssertEqual(month.winners.map(\.userID), [anna])

        let onlyFormer = ChoreScoreboard.month("2026-12", completions: [done(nil, "2026-12-02")], members: [anna])
        XCTAssertTrue(onlyFormer.winners.isEmpty)
        XCTAssertTrue(onlyFormer.hasActivity)
    }

    func testUnknownAccountStillCounts() {
        let month = ChoreScoreboard.month("2026-12", completions: [done(carl, "2026-12-02")], members: [anna])
        XCTAssertEqual(month.standings.map(\.userID), [carl, anna])
    }

    func testLookBack() {
        let completions = [
            done(anna, "2026-10-05"), done(ben, "2026-10-06", points: 3),
            done(anna, "2026-08-01"), done(anna, "2025-12-31"),
        ]
        let now = PlainDay.date(from: "2026-12-16", calendar: berlin)!
        let months = ChoreScoreboard.months(completions: completions, members: [anna, ben], now: now, calendar: berlin)
        XCTAssertEqual(months.map(\.key), ["2026-12", "2026-10", "2026-08", "2025-12"])
        XCTAssertFalse(months[0].hasActivity)
        XCTAssertEqual(months[1].winners.map(\.userID), [ben])
    }

    func testHeadlines() {
        func text(_ names: [String], me: Bool, current: Bool) -> String {
            ChoreScoreFormat.headline(names: names, includesMe: me, isCurrent: current)
        }
        XCTAssertEqual(text(["Du"], me: true, current: true), "Du führst")
        XCTAssertEqual(text(["Du"], me: true, current: false), "Du hast gewonnen")
        XCTAssertEqual(text(["Anna"], me: false, current: false), "Anna hat gewonnen")
        XCTAssertEqual(text(["Du", "Anna"], me: true, current: false), "Du und Anna habt gewonnen")
        XCTAssertEqual(text(["Anna", "Ben"], me: false, current: true), "Gleichstand: Anna und Ben führen")
        XCTAssertEqual(ChoreScoreFormat.title("2026-12", calendar: berlin), "Dezember 2026")
    }
}
