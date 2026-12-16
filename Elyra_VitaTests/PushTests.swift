#if DEBUG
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
}
#endif
