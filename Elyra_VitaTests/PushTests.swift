#if DEBUG
import Supabase
import XCTest
@testable import Elyra_Vita

/// Push-Mitteilungen für Haushaltspunkte (#186): alles, was ohne Apple und
/// ohne Server prüfbar ist.
final class PushTests: XCTestCase {
    private let task = UUID(uuidString: "6A1F0E2C-1B2D-4C3E-9F40-5A6B7C8D9E0F")!
    private let other = UUID(uuidString: "0B1C2D3E-4F50-4617-8293-A4B5C6D7E8F9")!

    func testAbmeldenAuchOhneVermerktesHochladen() {
        XCTAssertEqual(PushRegistration.tokenToForget(token: "ab12"), "ab12")
        XCTAssertNil(PushRegistration.tokenToForget(token: nil))
        XCTAssertNil(PushRegistration.tokenToForget(token: ""))
    }

    func testKennungAlsHex() {
        XCTAssertEqual(PushRegistration.hex(Data([0x00, 0x0F, 0xA0, 0xFF])), "000fa0ff")
    }

    private func profile(_ environment: String?) -> Data {
        var entitlements = "<key>application-identifier</key><string>X.de.pasukistudio.elyra-vita</string>"
        if let environment { entitlements += "<key>aps-environment</key><string>\(environment)</string>" }
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>Name</key><string>Test</string>
        <key>Entitlements</key><dict>\(entitlements)</dict></dict></plist>
        """
        // Wie im echten Profil: die Liste steckt zwischen binären Signaturdaten.
        return Data([0x30, 0x82, 0x00, 0xFF]) + Data(plist.utf8) + Data([0xA0, 0x82, 0x01])
    }

    func testUmgebungAusDemProfil() {
        XCTAssertEqual(PushEnvironment.from(provisioningProfile: profile("development")), .sandbox)
        XCTAssertEqual(PushEnvironment.from(provisioningProfile: profile("production")), .production)
        // App Store und TestFlight haben kein Profil im Paket.
        XCTAssertEqual(PushEnvironment.from(provisioningProfile: nil), .production)
        XCTAssertEqual(PushEnvironment.from(provisioningProfile: profile(nil)), .production)
        XCTAssertEqual(PushEnvironment.from(provisioningProfile: Data("kaputt".utf8)), .production)
    }

    func testErledigteRundenAusDemPush() {
        let info: [AnyHashable: Any] = [
            "aps": ["content-available": 1],
            "vita": ["kind": "chores", "done": [
                ["task": task.uuidString.lowercased(), "day": "2026-12-16"],
                ["task": "kein-uuid", "day": "2026-12-16"],
                ["task": other.uuidString, "day": "16.12.2026"],
            ]],
        ]
        XCTAssertEqual(PushPayload.done(from: info), [PushPayload.Done(taskID: task, day: "2026-12-16")])
        XCTAssertTrue(PushPayload.isChores(info))
        XCTAssertEqual(PushPayload.done(from: ["aps": ["alert": "x"]]), [])
        XCTAssertEqual(PushPayload.done(from: ["vita": ["kind": "anderes", "done": [["task": task.uuidString, "day": "2026-12-16"]]]]), [])
    }

    func testErinnerungenZurueckziehen() {
        let id = ChoreReminders.identifier(task: task, day: "2026-12-16")
        XCTAssertEqual(id, "chore-\(SyncFormat.key(task))-2026-12-16")
        let delivered = [
            id,
            ChoreReminders.identifier(task: task, day: "2026-12-15"),
            ChoreReminders.identifier(task: other, day: "2026-12-16"),
            "habit-\(task.uuidString)",
        ]
        XCTAssertEqual(
            ChoreReminders.deliveredToRemove(delivered, done: [.init(taskID: task, day: "2026-12-16")]),
            Array(delivered.prefix(2))
        )
    }

    func testAntippenOeffnetAufgaben() {
        XCTAssertTrue(HabitNotificationResponder.opensTasks(identifier: "abc", userInfo: ["vita": ["kind": "chores"]]))
        XCTAssertTrue(HabitNotificationResponder.opensTasks(identifier: "chore-x-2026-12-16", userInfo: [:]))
        XCTAssertFalse(HabitNotificationResponder.opensTasks(identifier: "habit-x", userInfo: [:]))
    }

    func testNurMitHaushaltUndServer() {
        XCTAssertTrue(PushRegistration.shouldRegister(signedIn: true, serverReady: true, hasHousehold: true))
        XCTAssertFalse(PushRegistration.shouldRegister(signedIn: true, serverReady: false, hasHousehold: true))
        XCTAssertFalse(PushRegistration.shouldRegister(signedIn: true, serverReady: true, hasHousehold: false))
        XCTAssertFalse(PushRegistration.shouldRegister(signedIn: false, serverReady: true, hasHousehold: true))
    }

    func testHochladenNurBeiAenderungOderEinmalAmTag() {
        let user = UUID()
        let record = PushRegistration.uploadRecord(user: user, token: "ab", environment: "sandbox", alerts: true)
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        XCTAssertTrue(PushRegistration.needsUpload(record: record, uploaded: nil, uploadedAt: nil, now: now))
        XCTAssertFalse(PushRegistration.needsUpload(record: record, uploaded: record, uploadedAt: now - 3600, now: now))
        XCTAssertTrue(PushRegistration.needsUpload(record: record, uploaded: record, uploadedAt: now - 86400, now: now))
        // Einstellung, Kennung oder Konto geändert.
        let off = PushRegistration.uploadRecord(user: user, token: "ab", environment: "sandbox", alerts: false)
        XCTAssertTrue(PushRegistration.needsUpload(record: off, uploaded: record, uploadedAt: now, now: now))
        let otherUser = PushRegistration.uploadRecord(user: UUID(), token: "ab", environment: "sandbox", alerts: true)
        XCTAssertTrue(PushRegistration.needsUpload(record: otherUser, uploaded: record, uploadedAt: now, now: now))
        // Uhr zurückgestellt: lieber neu melden.
        XCTAssertTrue(PushRegistration.needsUpload(record: record, uploaded: record, uploadedAt: now + 60, now: now))
    }

    @MainActor
    func testEinstellungWirdGemerkt() {
        let defaults = UserDefaults(suiteName: "PushTests-\(UUID())")!
        XCTAssertTrue(PushRegistration(defaults: defaults).completionAlerts)
        let push = PushRegistration(defaults: defaults)
        push.completionAlerts = false
        XCTAssertFalse(PushRegistration(defaults: defaults).completionAlerts)
        XCTAssertFalse(push.isOffered)
    }

    // MARK: - Neues auf der Einkaufsliste (#244)

    private func listNews(_ area: String, household: UUID = UUID()) -> [AnyHashable: Any] {
        ["aps": ["alert": ["title": "Einkauf"]],
         "vita": ["kind": "list_news", "area": area, "household": household.uuidString.lowercased()]]
    }

    func testAntippenOeffnetDenPassendenBereich() {
        func area(_ identifier: String, _ info: [AnyHashable: Any]) -> AppSection? {
            HabitNotificationResponder.section(identifier: identifier, userInfo: info)
        }
        XCTAssertEqual(area("shopping-1", listNews("shopping")), .shopping)
        XCTAssertEqual(area("todo-1", listNews("todo")), .tasks)
        XCTAssertEqual(area("abc", ["vita": ["kind": "chores"]]), .tasks)
        XCTAssertEqual(area("chore-x-2026-12-16", [:]), .tasks)
        XCTAssertEqual(area("habit-x", [HabitNotificationAction.habitIDKey: "x"]), .habits)
        XCTAssertEqual(area("snooze-habit-x", [:]), .habits)
        // Neuere Arten und Bereiche: nur die App öffnen, nicht die Gewohnheiten.
        XCTAssertNil(area("abc", ["vita": ["kind": "spaeter"]]))
        XCTAssertNil(area("abc", listNews("spaeter")))
    }

    func testKeinBannerUeberDemEinkauf() {
        let home = UUID()
        func hidden(_ info: [AnyHashable: Any], _ visible: Set<UUID>) -> Bool {
            HabitNotificationResponder.isAlreadyVisible(userInfo: info, households: visible)
        }
        XCTAssertTrue(hidden(listNews("shopping", household: home), [home]))
        XCTAssertFalse(hidden(listNews("shopping", household: home), []))
        XCTAssertFalse(hidden(listNews("shopping"), [home]), "anderer Haushalt")
        XCTAssertFalse(hidden(listNews("todo", household: home), [home]))
        XCTAssertFalse(hidden(["vita": ["kind": "chores"]], [home]))
        XCTAssertFalse(hidden([:], [home]))
    }

    func testArtenAendernDieMeldungDesGeraets() {
        let user = UUID()
        let before = PushRegistration.uploadRecord(user: user, token: "ab", environment: "sandbox", alerts: true)
        // Ohne Arten wie bisher: kein erneutes Hochladen nur wegen der neuen App-Version.
        XCTAssertEqual(before, "\(SyncFormat.key(user))|ab|sandbox|true")
        let after = PushRegistration.uploadRecord(
            user: user, token: "ab", environment: "sandbox", alerts: true, features: [ListNews.feature]
        )
        XCTAssertTrue(PushRegistration.needsUpload(record: after, uploaded: before, uploadedAt: .now, now: .now))
    }

    func testAnsehenWirdSparsamGemeldet() {
        let opened = Date(timeIntervalSince1970: 2_000_000_000)
        func mark(synced: TimeInterval?, marked: TimeInterval?, news: Bool = false) -> Bool {
            ListNews.shouldMark(
                visibleSince: opened, syncedAt: synced.map { opened + $0 },
                markedSync: marked.map { opened + $0 }, receivedNews: news
            )
        }
        XCTAssertFalse(mark(synced: nil, marked: nil))
        // Alter Stand vom letzten Start: erst der nächste Abgleich zählt.
        XCTAssertFalse(mark(synced: -3600, marked: nil, news: true))
        // Gerade noch frisch genug, und dann noch einmal mit einem Stand von nach dem Öffnen.
        XCTAssertTrue(mark(synced: -30, marked: nil))
        XCTAssertFalse(mark(synced: -30, marked: -30, news: true))
        XCTAssertTrue(mark(synced: 15, marked: -30))
        // Danach nur, wenn etwas kam.
        XCTAssertFalse(mark(synced: 60, marked: 15))
        XCTAssertTrue(mark(synced: 60, marked: 15, news: true))
        // Neuer Besuch.
        XCTAssertTrue(mark(synced: 5, marked: -500))
    }

    /// Banner bleiben nur weg, wenn alles Neue auf der gezeigten Liste stehen muss.
    func testGanzSichtbarNurBeiEinerGeteiltenListe() {
        let home = UUID(), a = UUID(), b = UUID(), mine = UUID()
        func visible(_ list: UUID?, _ households: [UUID: UUID]) -> Set<UUID> {
            ListNews.fullyVisible(showing: list, lists: [a, b, mine], sharedWith: households)
        }
        XCTAssertEqual(visible(a, [a: home]), [home])
        XCTAssertEqual(visible(a, [a: home, b: UUID()]), [home])
        XCTAssertEqual(visible(a, [a: home, b: home]), [])
        XCTAssertEqual(visible(mine, [a: home]), [])
        XCTAssertEqual(visible(nil, [a: home]), [])
    }

    /// „Gesehen“ gilt je Haushalt: erst, wenn keine andere Liste Ungesehenes hat.
    @MainActor
    func testGesehenErstWennNichtsAufAnderenListenWartet() throws {
        let name = "ListNewsTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let news = ListNews(defaults: defaults)
        let home = UUID(), a = UUID(), b = UUID(), mine = UUID(), milk = UUID(), soap = UUID(), new = UUID()
        let shared = [a: home, b: home]
        var open: [UUID: Set<UUID>] = [a: [milk], b: [soap], mine: [UUID()]]
        XCTAssertEqual(news.see(list: a, openItems: open, sharedWith: shared), [], "auf b wartet Seife")
        XCTAssertEqual(news.see(list: b, openItems: open, sharedWith: shared), [home])
        XCTAssertEqual(news.see(list: a, openItems: open, sharedWith: shared), [home])
        // Neues auf b, gezeigt wird a.
        open[b]?.insert(new)
        XCTAssertEqual(news.see(list: a, openItems: open, sharedWith: shared), [])
        XCTAssertEqual(news.see(list: mine, openItems: open, sharedWith: shared), [], "eigene Liste meldet nie")
        // Selbst hinzugefügt ist nichts Neues.
        news.addedHere(new, to: b)
        XCTAssertEqual(news.see(list: a, openItems: open, sharedWith: shared), [home])
        // Erledigt sich ohne Ansehen: b ist gelöscht.
        open[b] = nil
        XCTAssertEqual(news.see(list: a, openItems: open, sharedWith: shared), [home])
    }

    func testZielNenntAufgabenUndHaushalt() throws {
        let home = UUID(), task = UUID()
        let shopping = try XCTUnwrap(HabitNotificationResponder.target(
            identifier: "x", userInfo: listNews("shopping", household: home)))
        XCTAssertEqual(shopping, NotificationTarget(section: .shopping, household: home))
        let reminder = try XCTUnwrap(HabitNotificationResponder.target(
            identifier: "chore-\(task.uuidString)-2026-12-16", userInfo: [:]))
        XCTAssertEqual(reminder, NotificationTarget(section: .tasks, tasks: [task]))
        XCTAssertNil(HabitNotificationResponder.target(identifier: "x", userInfo: listNews("spaeter")))
    }

    @MainActor
    func testOhneServerUnterstuetzungNichts() async {
        let defaults = UserDefaults(suiteName: "ListNewsTests-\(UUID())")!
        let news = ListNews(defaults: defaults)
        let user = UUID()
        news.restore(user: user)
        XCTAssertFalse(news.isAvailable)
        XCTAssertTrue(news.isEnabled)
        XCTAssertFalse(PushRegistration(defaults: defaults).offersListNews)
        // Gemerkter Stand gilt nur für dieses Konto.
        defaults.set(true, forKey: ListNews.Keys.available(user))
        defaults.set(false, forKey: ListNews.Keys.enabled(user))
        news.restore(user: user)
        XCTAssertTrue(news.isAvailable)
        XCTAssertFalse(news.isEnabled)
        news.restore(user: UUID())
        XCTAssertFalse(news.isAvailable)
        XCTAssertTrue(news.isEnabled)
        // Auf dem Server zurückgebaut.
        news.restore(user: user)
        news.serverLostSupport()
        news.restore(user: user)
        XCTAssertFalse(news.isAvailable)
    }

    func testFehlendeServerteileErkennen() {
        XCTAssertTrue(ListNews.isMissing(PostgrestError(code: "PGRST202", message: "x")))
        XCTAssertTrue(ListNews.isMissing(PostgrestError(code: "PGRST205", message: "x")))
        XCTAssertFalse(ListNews.isMissing(PostgrestError(code: "42501", message: "permission denied")))
        XCTAssertFalse(ListNews.isMissing(URLError(.notConnectedToInternet)))
    }
}
#endif
