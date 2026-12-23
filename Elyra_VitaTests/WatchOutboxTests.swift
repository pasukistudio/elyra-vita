import XCTest

@testable import Elyra_Vita

@MainActor
final class WatchOutboxTests: XCTestCase {
    private struct Entry: WatchPending, Equatable {
        var name: String
        var sentAt: Date?
    }

    private struct Unencodable: Error {}

    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func send(_ queue: inout [Entry], isDue: ((Entry) -> Bool)? = nil) -> [String] {
        var delivered: [String] = []
        WatchOutbox.send(&queue, now: now, isDue: isDue, userInfo: { entry in
            if entry.name == "kaputt" { throw Unencodable() }
            return ["name": entry.name]
        }, deliver: { delivered.append($0["name"] as? String ?? "") })
        return delivered
    }

    func testSendsNewAndOverdueEntriesInQueueOrder() {
        let recent = now.addingTimeInterval(-299)
        var queue = [
            Entry(name: "neu"),
            Entry(name: "frisch", sentAt: recent),
            Entry(name: "alt", sentAt: now.addingTimeInterval(-300)),
        ]

        XCTAssertEqual(send(&queue), ["neu", "alt"])
        XCTAssertEqual(queue.map(\.sentAt), [now, recent, now])
    }

    func testEntryThatCannotBeEncodedStaysDue() {
        var queue = [Entry(name: "kaputt"), Entry(name: "gut")]

        XCTAssertEqual(send(&queue), ["gut"])
        XCTAssertNil(queue[0].sentAt)
    }

    func testOwnDueRuleReplacesTheUsualOne() {
        var queue = [Entry(name: "a"), Entry(name: "b", sentAt: now)]

        XCTAssertEqual(send(&queue) { $0.name == "b" }, ["b"])
        XCTAssertNil(queue[0].sentAt)
    }

    /// Eine Schlange, die eine ältere Version der Uhr gespeichert hat, muss lesbar bleiben.
    func testStoredQueueKeepsItsFormat() throws {
        let suite = "WatchOutboxTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let stored = #"[{"request":{"id":"00000000-0000-0000-0000-000000000001","habitID":"00000000-0000-0000-0000-000000000002","day":800000000,"isDone":true},"sentAt":800000100}]"#
        defaults.set(Data(stored.utf8), forKey: "watch.habitQueue")

        let queue = try XCTUnwrap(WatchDefaults.load([PendingHabit].self, key: "watch.habitQueue", from: defaults))
        XCTAssertEqual(queue.first?.request.day, Date(timeIntervalSinceReferenceDate: 800_000_000))
        XCTAssertEqual(queue.first?.sentAt, Date(timeIntervalSinceReferenceDate: 800_000_100))

        WatchDefaults.save(queue, key: "kopie", to: defaults)
        XCTAssertEqual(WatchDefaults.load([PendingHabit].self, key: "kopie", from: defaults), queue)
    }

    /// Ist das iPhone erreichbar, wartet eine Zeile nicht fünf Minuten auf den
    /// nächsten Versuch: Die Nachricht weckt die App dort sofort.
    func testReachablePhoneGetsQuickerRetry() {
        var queue = [Entry(name: "eben", sentAt: now.addingTimeInterval(-10)), Entry(name: "vorhin", sentAt: now.addingTimeInterval(-31))]
        var delivered: [String] = []
        WatchOutbox.send(&queue, now: now, reachable: true, userInfo: { ["name": $0.name] }) {
            delivered.append($0["name"] as? String ?? "")
        }
        XCTAssertEqual(delivered, ["vorhin"])
        XCTAssertFalse(WatchOutbox.isDue(Entry(name: "x", sentAt: now.addingTimeInterval(-31)), now: now))
    }

    /// Liegt dieselbe Übertragung noch beim System, kommt keine Kopie dazu.
    func testOutstandingTransferIsRecognized() throws {
        let request = WatchChoreRequest(id: UUID(), taskID: UUID(), expectedDue: "2026-12-17", doneOn: "2026-12-17")
        let info = try WatchListMessage.userInfo(for: request)
        let again = try WatchListMessage.userInfo(for: request)
        let other = try WatchListMessage.userInfo(
            for: WatchChoreRequest(id: UUID(), taskID: request.taskID, expectedDue: "2026-12-17", doneOn: "2026-12-17")
        )
        XCTAssertTrue(WatchOutbox.isOutstanding(again, in: [other, info]))
        XCTAssertFalse(WatchOutbox.isOutstanding(other, in: [info]))
        XCTAssertFalse(WatchOutbox.isOutstanding(info, in: []))
    }

    /// Die Datumsformate der Nachrichten bleiben je Art fest: Alte und neue
    /// Versionen auf iPhone und Uhr müssen sich weiter verstehen.
    func testCodingKeepsDateFormatPerKind() throws {
        struct Stamp: Codable, Equatable { var at: Date }
        let stamp = Stamp(at: now)

        let iso = try WatchCoding.iso8601.encode(stamp)
        XCTAssertEqual(String(decoding: iso, as: UTF8.self), #"{"at":"2026-05-09T06:13:20Z"}"#)
        let plain = try WatchCoding.plain.encode(stamp)
        XCTAssertEqual(String(decoding: plain, as: UTF8.self), #"{"at":800000000}"#)

        XCTAssertEqual(WatchCoding.iso8601.decode(Stamp.self, key: "k", from: ["k": iso]), stamp)
        XCTAssertEqual(WatchCoding.plain.decode(Stamp.self, key: "k", from: ["k": plain]), stamp)
        XCTAssertNil(WatchCoding.plain.decode(Stamp.self, key: "k", from: ["k": iso]))
        XCTAssertNil(WatchCoding.iso8601.decode(Stamp.self, key: "fehlt", from: ["k": iso]))
    }

    // MARK: - Nach dem Stand fragen

    /// Jedes Öffnen fragt, aber nicht öfter als im Mindestabstand; eine zu
    /// frühe Anfrage geht danach noch raus.
    func testOpeningAsksForStateThrottled() {
        var throttle = WatchStateRequestThrottle()
        XCTAssertFalse(throttle.takeRequest(now: now, reachable: true, repeats: false), "ohne Öffnen keine Anfrage")

        throttle.appBecameActive()
        XCTAssertTrue(throttle.takeRequest(now: now, reachable: true, repeats: false))
        XCTAssertFalse(throttle.takeRequest(now: now.addingTimeInterval(300), reachable: true, repeats: false), "nur einmal je Öffnen")

        throttle = WatchStateRequestThrottle()
        throttle.appBecameActive()
        XCTAssertTrue(throttle.takeRequest(now: now, reachable: true, repeats: false))
        throttle.appBecameActive()
        XCTAssertFalse(throttle.takeRequest(now: now.addingTimeInterval(29), reachable: true, repeats: false))
        XCTAssertTrue(throttle.takeRequest(now: now.addingTimeInterval(30), reachable: true, repeats: false))
    }

    /// Ist das iPhone nicht erreichbar, bleibt die Anfrage offen, bis es wieder
    /// da ist oder die Uhr-App in den Hintergrund geht.
    func testRequestWaitsForReachablePhone() {
        var throttle = WatchStateRequestThrottle()
        throttle.appBecameActive()
        XCTAssertFalse(throttle.takeRequest(now: now, reachable: false, repeats: false))
        XCTAssertNil(throttle.lastSentAt)
        XCTAssertTrue(throttle.takeRequest(now: now.addingTimeInterval(1), reachable: true, repeats: false))

        throttle.appBecameActive()
        throttle.appLeftForeground()
        XCTAssertFalse(throttle.takeRequest(now: now.addingTimeInterval(100), reachable: true, repeats: false))
    }

    /// Offene Liste oder veralteter Stand: einmal pro Minute. Eine gescheiterte
    /// Anfrage folgt schon nach dem Mindestabstand.
    func testRepeatsEveryMinuteAndRetriesFailuresSooner() {
        var throttle = WatchStateRequestThrottle()
        XCTAssertTrue(throttle.takeRequest(now: now, reachable: true, repeats: true))
        XCTAssertFalse(throttle.takeRequest(now: now.addingTimeInterval(59), reachable: true, repeats: true))
        XCTAssertTrue(throttle.takeRequest(now: now.addingTimeInterval(60), reachable: true, repeats: true))

        throttle.sendingFailed()
        XCTAssertFalse(throttle.takeRequest(now: now.addingTimeInterval(75), reachable: true, repeats: false))
        XCTAssertTrue(throttle.takeRequest(now: now.addingTimeInterval(90), reachable: true, repeats: false))
        // Uhrzeit zurückgestellt: nicht stundenlang schweigen.
        XCTAssertTrue(throttle.takeRequest(now: now.addingTimeInterval(-3600), reachable: true, repeats: true))
    }
}
