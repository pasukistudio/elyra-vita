import XCTest
@testable import Elyra_Vita

/// Haushaltspunkte auf der Uhr: Stand bauen, übertragen und anzeigen.
@MainActor
final class WatchScoreTests: XCTestCase {
    private let me = UUID(), anna = UUID(), ben = UUID()

    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    /// 18.12.2026 12:00 in Berlin.
    private var now: Date { ISO8601DateFormatter().date(from: "2026-12-18T11:00:00Z")! }

    private func list(_ name: String, points: Bool = true) -> TodoList {
        let list = TodoList(name: name)
        list.countsPoints = points
        list.updatedAt = .distantPast
        return list
    }

    private func done(_ user: UUID?, in list: TodoList, _ day: String, points: Int = 1, at: Date? = nil) -> TaskCompletion {
        let completion = TaskCompletion(householdID: UUID(), listID: list.id, taskID: UUID())
        completion.userID = user
        completion.doneOn = day
        completion.points = points
        completion.createdAt = at ?? now
        return completion
    }

    private func names(_ user: UUID?) -> String {
        switch user {
        case me: "Du"
        case anna: "Anna"
        case ben: "Ben"
        default: "Mitglied"
        }
    }

    private func build(_ lists: [TodoList], _ completions: [TaskCompletion], me: UUID?, members: [UUID]? = nil) -> WatchScoreState {
        WatchScoreIntake.state(
            lists: lists, completions: completions, me: me,
            members: { _ in members ?? [self.me, self.anna] },
            name: names, now: now, calendar: berlin
        )
    }

    // MARK: - Bauen

    func testRanksPointsAndNamesWithDu() throws {
        let home = list("Haushalt")
        let state = build([home], [
            done(me, in: home, "2026-12-02", points: 5),
            done(anna, in: home, "2026-12-03", points: 3),
            done(me, in: home, "2026-12-04", points: 0), // ausgelassen
            done(anna, in: home, "2026-11-30", points: 5), // Vormonat
        ], me: me)
        let board = try XCTUnwrap(state.boards.first)
        XCTAssertEqual(board.month, "2026-12")
        XCTAssertEqual(board.listName, "Haushalt")
        XCTAssertEqual(board.standings.map(\.name), ["Du", "Anna"])
        XCTAssertEqual(board.standings.map(\.points), [5, 3])
        XCTAssertEqual(board.standings.map(\.rank), [1, 2])
        XCTAssertEqual(board.standings.map(\.isMe), [true, false])
        XCTAssertEqual(board.standings.map(\.isLeader), [true, false])
        XCTAssertEqual(board.headline, "Du führst")
        XCTAssertEqual(state.builtAt, now)
    }

    func testTieSharesRank() throws {
        let home = list("Haushalt")
        let state = build([home], [
            done(me, in: home, "2026-12-02", points: 3),
            done(anna, in: home, "2026-12-03", points: 3),
        ], me: me)
        let board = try XCTUnwrap(state.boards.first)
        XCTAssertEqual(board.standings.map(\.rank), [1, 1])
        XCTAssertEqual(board.standings.map(\.isLeader), [true, true])
        XCTAssertTrue(board.headline.hasPrefix("Gleichstand"))
    }

    func testEmptyWithoutAccountOrPointList() {
        let home = list("Haushalt")
        XCTAssertTrue(build([home], [], me: nil).boards.isEmpty)
        XCTAssertTrue(build([list("Privat", points: false)], [], me: me).boards.isEmpty)
        let archived = list("Alt")
        archived.isArchived = true
        XCTAssertTrue(build([archived], [], me: me).boards.isEmpty)
    }

    func testNewMonthWithoutPointsSaysSo() throws {
        let home = list("Haushalt")
        let board = try XCTUnwrap(build([home], [done(me, in: home, "2026-11-30", points: 4)], me: me).boards.first)
        XCTAssertEqual(board.standings.map(\.points), [0, 0])
        XCTAssertEqual(board.headline, "Noch keine Punkte")
        XCTAssertFalse(board.standings.contains(where: \.isLeader))
    }

    func testLastUsedListFirstAndLimits() {
        let old = list("Alt"), recent = list("Neu"), third = list("Drei"), fourth = list("Vier")
        let state = build([old, recent, third, fourth], [
            done(me, in: old, "2026-12-01", at: now.addingTimeInterval(-3600)),
            done(me, in: recent, "2026-12-02", at: now),
        ], me: me)
        XCTAssertEqual(state.boards.count, WatchScoreIntake.maxBoards)
        XCTAssertEqual(state.boards.first?.listName, "Neu")
        XCTAssertEqual(state.boards.dropFirst().first?.listName, "Alt")

        let crowd = (0..<9).map { _ in UUID() }
        let many = build([recent], [], me: me, members: [me] + crowd)
        XCTAssertEqual(many.boards.first?.standings.count, WatchScoreIntake.maxPeople)
    }

    func testUnknownMemberIsNamedMitglied() throws {
        let home = list("Haushalt")
        let stranger = UUID()
        let board = try XCTUnwrap(build([home], [done(stranger, in: home, "2026-12-05", points: 2)], me: me, members: [me]).boards.first)
        XCTAssertEqual(board.standings.first?.name, "Mitglied")
    }

    // MARK: - Übertragen

    func testRoundTripThroughContext() throws {
        let home = list("Haushalt")
        let state = build([home], [done(me, in: home, "2026-12-02", points: 2)], me: me)
        let context = try WatchScoreMessage.context(for: state)
        XCTAssertEqual(WatchScoreMessage.state(from: context), state)
        XCTAssertNil(WatchScoreMessage.state(from: [:]))
        // Eigener Schlüssel, getrennt von den Listen.
        XCTAssertNil(WatchListMessage.state(from: context))
    }

    func testResendOnlyOnChangeOrAge() {
        let board = WatchScoreBoard(listID: UUID(), listName: "H", month: "2026-12", headline: "Du führst",
                                    standings: [WatchScoreRow(name: "Du", points: 1, rank: 1, isMe: true, isLeader: true)])
        let sent = WatchScoreState(boards: [board], builtAt: now)
        XCTAssertTrue(WatchConnector.scoreChanged(sent, since: nil))
        XCTAssertFalse(WatchConnector.scoreChanged(WatchScoreState(boards: [board], builtAt: now.addingTimeInterval(60)), since: sent))
        XCTAssertTrue(WatchConnector.scoreChanged(WatchScoreState(boards: [], builtAt: now), since: sent))
        XCTAssertTrue(WatchConnector.scoreChanged(WatchScoreState(boards: [board], builtAt: now.addingTimeInterval(7 * 3600)), since: sent))
    }

    // MARK: - Anzeige

    private func board(_ rows: [WatchScoreRow], month: String = "2026-12", name: String = "Haushalt") -> WatchScoreBoard {
        WatchScoreBoard(listID: UUID(), listName: name, month: month, headline: "Du führst", standings: rows)
    }

    private let du = WatchScoreRow(name: "Du", points: 42, rank: 1, isMe: true, isLeader: true)
    private let annaRow = WatchScoreRow(name: "Anna", points: 38, rank: 2, isMe: false, isLeader: false)

    func testValueForTwoAndMorePeople() {
        XCTAssertEqual(WatchScoreFormat.value(board([annaRow, du])), "42 : 38")
        let benRow = WatchScoreRow(name: "Ben", points: 1, rank: 3, isMe: false, isLeader: false)
        XCTAssertEqual(WatchScoreFormat.value(board([du, annaRow, benRow])), "Platz 1 · 42")
        XCTAssertEqual(WatchScoreFormat.valueLines(board([du, annaRow])), ["Platz 1", "42 Punkte"])
        XCTAssertEqual(WatchScoreFormat.points(1), "1 Punkt")
        XCTAssertEqual(WatchScoreFormat.title(board([du], name: "  ")), "Punkte")
        XCTAssertEqual(WatchScoreFormat.title(board([du])), "Haushalt")
    }

    func testStatusFallbacks() {
        XCTAssertEqual(WatchScoreFormat.status(nil, now: now, calendar: berlin), .notLoaded)
        XCTAssertEqual(WatchScoreFormat.status(WatchScoreState(boards: [], builtAt: now), now: now, calendar: berlin), .empty)
        let december = board([du, annaRow])
        XCTAssertEqual(WatchScoreFormat.status(WatchScoreState(boards: [december], builtAt: now), now: now, calendar: berlin),
                       .current(december))
        // Am 1. Januar zeigt die Uhr die Dezember-Zahlen nicht mehr als aktuell.
        let january = ISO8601DateFormatter().date(from: "2026-12-31T23:30:00Z")!
        XCTAssertEqual(WatchScoreFormat.status(WatchScoreState(boards: [december], builtAt: now), now: january, calendar: berlin),
                       .newMonth(december))
    }

    func testStaleAfterTwelveHours() {
        let state = WatchScoreState(boards: [], builtAt: now)
        XCTAssertFalse(WatchScoreFormat.isStale(state, now: now.addingTimeInterval(11 * 3600)))
        XCTAssertTrue(WatchScoreFormat.isStale(state, now: now.addingTimeInterval(13 * 3600)))
    }

    func testSpokenTexts() {
        XCTAssertEqual(WatchScoreFormat.spokenCard(.current(board([du, annaRow]))),
                       "Haushaltspunkte, Platz 1 von 2, du 42 Punkte, Anna 38 Punkte")
        XCTAssertEqual(WatchScoreFormat.spokenCard(.notLoaded), "Haushaltspunkte, noch nicht geladen")
        XCTAssertEqual(WatchScoreFormat.spokenRow(annaRow), "Platz 2, Anna, 38 Punkte")
        XCTAssertEqual(WatchScoreFormat.spokenRow(du), "Platz 1, du, 42 Punkte, vorn")
    }
}
