import XCTest
@testable import Elyra_Vita

@MainActor
final class ChorePrizesTests: XCTestCase {
    private final class FakeBackend: ChorePrizeBackend {
        var rows: [ChorePrizeRow] = []
        var fetchError: Error?
        var setError: Error?
        var fetched: [UUID] = []
        var sets: [(UUID, String, String)] = []

        func fetch(list: UUID) async throws -> [ChorePrizeRow] {
            fetched.append(list)
            if let fetchError { throw fetchError }
            return rows
        }

        func set(list: UUID, month: String, prize: String) async throws {
            if let setError { throw setError }
            sets.append((list, month, prize))
        }
    }

    private struct ServerError: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private var defaults: UserDefaults!
    private let suite = "ChorePrizesTests"
    private let list = UUID()

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    private func make(_ backend: FakeBackend, signedIn: Bool = true) -> ChorePrizes {
        ChorePrizes(backend: backend, isSignedIn: { signedIn }, defaults: defaults)
    }

    // MARK: Regeln

    func testNormalizedTextAndLength() {
        XCTAssertEqual(ChorePrizeRules.normalized("  Pizza \n ausgeben  "), "Pizza ausgeben")
        XCTAssertEqual(ChorePrizeRules.normalized("   "), "")
        XCTAssertFalse(ChorePrizeRules.isTooLong(String(repeating: "x", count: 80)))
        XCTAssertTrue(ChorePrizeRules.isTooLong(String(repeating: "x", count: 81)))
        XCTAssertFalse(ChorePrizeRules.isTooLong(String(repeating: "x", count: 80) + "   "))
    }

    func testEditableMonthsFollowDeviceCalendar() {
        // 31.12. 23:30 UTC ist in Berlin schon Januar.
        let now = date("2026-12-31T23:30:00Z")
        XCTAssertEqual(ChorePrizeRules.editableMonths(now: now, calendar: berlin), ["2027-01", "2027-02"])
        XCTAssertFalse(ChorePrizeRules.isEditable("2026-12", now: now, calendar: berlin))
        XCTAssertTrue(ChorePrizeRules.isEditable("2027-02", now: now, calendar: berlin))
        XCTAssertFalse(ChorePrizeRules.isEditable("2027-03", now: now, calendar: berlin))
    }

    func testServerMonthConversion() {
        XCTAssertEqual(ChorePrizeRules.serverMonth("2026-12"), "2026-12-01")
        XCTAssertEqual(ChorePrizeRules.monthKey(fromServer: "2026-12-01"), "2026-12")
        XCTAssertNil(ChorePrizeRules.monthKey(fromServer: "kaputt"))
    }

    func testServerMessagesInGerman() {
        XCTAssertEqual(ChorePrizeRules.message(forServerMessage: "month closed"), "Dieser Monat ist vorbei. Sein Preis bleibt, wie er ist.")
        XCTAssertTrue(ChorePrizeRules.message(forServerMessage: "prize too long").contains("80 Zeichen"))
        XCTAssertTrue(ChorePrizeRules.isMissingOnServer("PGRST205 Could not find the table 'public.household_prizes' in the schema cache"))
        XCTAssertTrue(ChorePrizeRules.isMissingOnServer("relation \"public.household_prizes\" does not exist"))
        XCTAssertFalse(ChorePrizeRules.isMissingOnServer("list not found"))
    }

    // MARK: Laden

    func testRefreshFillsCacheAndSurvivesRestart() async {
        let backend = FakeBackend()
        backend.rows = [
            ChorePrizeRow(list_id: list, month: "2026-12-01", prize: "Pizza ausgeben"),
            ChorePrizeRow(list_id: list, month: "2026-11-01", prize: "Kino"),
        ]
        let prizes = make(backend)
        XCTAssertFalse(prizes.isAvailable)
        await prizes.refresh(list: list)
        XCTAssertTrue(prizes.isAvailable)
        XCTAssertEqual(prizes.prize(list: list, month: "2026-12"), "Pizza ausgeben")
        XCTAssertEqual(prizes.prize(list: list, month: "2026-11"), "Kino")

        // Neuer Start ohne Netz: der gespeicherte Stand bleibt.
        let offline = FakeBackend()
        offline.fetchError = URLError(.notConnectedToInternet)
        let restarted = make(offline)
        await restarted.refresh(list: list)
        XCTAssertTrue(restarted.isAvailable)
        XCTAssertEqual(restarted.prize(list: list, month: "2026-12"), "Pizza ausgeben")
    }

    func testRefreshReplacesRemovedPrizes() async {
        let backend = FakeBackend()
        backend.rows = [ChorePrizeRow(list_id: list, month: "2026-12-01", prize: "Pizza")]
        let prizes = make(backend)
        await prizes.refresh(list: list)
        backend.rows = []
        await prizes.refresh(list: list)
        XCTAssertNil(prizes.prize(list: list, month: "2026-12"))
        XCTAssertTrue(prizes.isAvailable)
    }

    func testMissingTableKeepsFeatureHidden() async {
        let backend = FakeBackend()
        backend.fetchError = ServerError("Could not find the table 'public.household_prizes' in the schema cache")
        let prizes = make(backend)
        await prizes.refresh(list: list)
        XCTAssertFalse(prizes.isAvailable)
        XCTAssertNil(defaults.object(forKey: ChorePrizes.availableKey))
    }

    func testNoRequestWithoutAccount() async {
        let backend = FakeBackend()
        let prizes = make(backend, signedIn: false)
        await prizes.refresh(list: list)
        XCTAssertTrue(backend.fetched.isEmpty)
        let message = await prizes.save("Pizza", list: list, month: ChoreScoreboard.monthKey(for: .now))
        XCTAssertEqual(message, "Dafür brauchst du ein Konto im Haushalt. Melde dich unter Profil › Haushalt und Konto an.")
        XCTAssertTrue(backend.sets.isEmpty)
    }

    // MARK: Speichern

    func testSaveSetsAndClears() async {
        let backend = FakeBackend()
        let prizes = make(backend)
        let now = date("2026-12-16T10:00:00Z")
        let first = await prizes.save("  Pizza\nausgeben ", list: list, month: "2026-12", now: now, calendar: berlin)
        XCTAssertNil(first)
        XCTAssertEqual(backend.sets.last?.1, "2026-12-01")
        XCTAssertEqual(backend.sets.last?.2, "Pizza ausgeben")
        XCTAssertEqual(prizes.prize(list: list, month: "2026-12"), "Pizza ausgeben")

        let next = await prizes.save("Kino", list: list, month: "2027-01", now: now, calendar: berlin)
        XCTAssertNil(next)
        XCTAssertEqual(prizes.prize(list: list, month: "2027-01"), "Kino")

        let cleared = await prizes.save("   ", list: list, month: "2026-12", now: now, calendar: berlin)
        XCTAssertNil(cleared)
        XCTAssertEqual(backend.sets.last?.2, "")
        XCTAssertNil(prizes.prize(list: list, month: "2026-12"))
    }

    func testSaveRejectsPastMonthAndLongTextLocally() async {
        let backend = FakeBackend()
        let prizes = make(backend)
        let now = date("2026-12-16T10:00:00Z")
        let past = await prizes.save("Eis", list: list, month: "2026-11", now: now, calendar: berlin)
        XCTAssertEqual(past, "Dieser Monat ist vorbei. Sein Preis bleibt, wie er ist.")
        let long = await prizes.save(String(repeating: "x", count: 81), list: list, month: "2026-12", now: now, calendar: berlin)
        XCTAssertEqual(long, "Der Preis darf höchstens 80 Zeichen lang sein.")
        XCTAssertTrue(backend.sets.isEmpty)
    }

    func testSaveOfflineGivesHonestMessageAndKeepsCache() async {
        let backend = FakeBackend()
        let prizes = make(backend)
        let now = date("2026-12-16T10:00:00Z")
        _ = await prizes.save("Pizza", list: list, month: "2026-12", now: now, calendar: berlin)
        backend.setError = URLError(.notConnectedToInternet)
        let message = await prizes.save("Kino", list: list, month: "2026-12", now: now, calendar: berlin)
        XCTAssertEqual(message, "Keine Verbindung. Den Preis kannst du nur mit Internet ändern.")
        XCTAssertEqual(prizes.prize(list: list, month: "2026-12"), "Pizza")
    }

    func testServerRejectionIsTranslated() async {
        let backend = FakeBackend()
        backend.setError = ServerError("list not found")
        let prizes = make(backend)
        let message = await prizes.save("Pizza", list: list, month: "2026-12", now: date("2026-12-16T10:00:00Z"), calendar: berlin)
        XCTAssertEqual(message, "Die Liste gehört nicht mehr zu deinem Haushalt.")
    }

    // MARK: Aufräumen

    func testClearAndKeepOnlySharedLists() async {
        let other = UUID()
        let backend = FakeBackend()
        let prizes = make(backend)
        let now = date("2026-12-16T10:00:00Z")
        _ = await prizes.save("Pizza", list: list, month: "2026-12", now: now, calendar: berlin)
        _ = await prizes.save("Kino", list: other, month: "2026-12", now: now, calendar: berlin)

        prizes.keep(lists: [list])
        XCTAssertEqual(prizes.prize(list: list, month: "2026-12"), "Pizza")
        XCTAssertNil(prizes.prize(list: other, month: "2026-12"))
        XCTAssertNil(make(backend).prize(list: other, month: "2026-12"))

        prizes.clear()
        XCTAssertNil(prizes.prize(list: list, month: "2026-12"))
        XCTAssertFalse(prizes.isAvailable)
        XCTAssertNil(defaults.object(forKey: ChorePrizes.prizesKey))
        XCTAssertFalse(make(backend).isAvailable)
    }
}
