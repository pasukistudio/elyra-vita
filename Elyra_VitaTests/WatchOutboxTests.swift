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
        XCTAssertFalse(throttle.takeRequest(now: now, reachable: true, isListOpen: false, isStale: false), "ohne Öffnen keine Anfrage")

        throttle.appBecameActive()
        XCTAssertTrue(throttle.takeRequest(now: now, reachable: true, isListOpen: false, isStale: false))
        XCTAssertFalse(throttle.takeRequest(now: now.addingTimeInterval(300), reachable: true, isListOpen: false, isStale: false), "nur einmal je Öffnen")

        throttle = WatchStateRequestThrottle()
        throttle.appBecameActive()
        XCTAssertTrue(throttle.takeRequest(now: now, reachable: true, isListOpen: false, isStale: false))
        throttle.appBecameActive()
        XCTAssertFalse(throttle.takeRequest(now: now.addingTimeInterval(29), reachable: true, isListOpen: false, isStale: false))
        XCTAssertTrue(throttle.takeRequest(now: now.addingTimeInterval(30), reachable: true, isListOpen: false, isStale: false))
    }

    /// Ist das iPhone nicht erreichbar, bleibt die Anfrage offen, bis es wieder
    /// da ist oder die Uhr-App in den Hintergrund geht.
    func testRequestWaitsForReachablePhone() {
        var throttle = WatchStateRequestThrottle()
        throttle.appBecameActive()
        XCTAssertFalse(throttle.takeRequest(now: now, reachable: false, isListOpen: false, isStale: false))
        XCTAssertNil(throttle.lastSentAt)
        XCTAssertTrue(throttle.takeRequest(now: now.addingTimeInterval(1), reachable: true, isListOpen: false, isStale: false))

        throttle.appBecameActive()
        throttle.appLeftForeground()
        XCTAssertFalse(throttle.takeRequest(now: now.addingTimeInterval(100), reachable: true, isListOpen: false, isStale: false))
    }

    /// Offene Liste: einmal pro Minute. Eine gescheiterte
    /// Anfrage folgt schon nach dem Mindestabstand.
    func testRepeatsEveryMinuteAndRetriesFailuresSooner() {
        var throttle = WatchStateRequestThrottle()
        XCTAssertTrue(throttle.takeRequest(now: now, reachable: true, isListOpen: true, isStale: false))
        XCTAssertFalse(throttle.takeRequest(now: now.addingTimeInterval(59), reachable: true, isListOpen: true, isStale: false))
        XCTAssertTrue(throttle.takeRequest(now: now.addingTimeInterval(60), reachable: true, isListOpen: true, isStale: false))

        throttle.sendingFailed()
        XCTAssertFalse(throttle.takeRequest(now: now.addingTimeInterval(75), reachable: true, isListOpen: false, isStale: false))
        XCTAssertTrue(throttle.takeRequest(now: now.addingTimeInterval(90), reachable: true, isListOpen: false, isStale: false))
        // Uhrzeit zurückgestellt: nicht stundenlang schweigen.
        XCTAssertTrue(throttle.takeRequest(now: now.addingTimeInterval(-3600), reachable: true, isListOpen: true, isStale: false))
    }

    /// Bleibt der Stand veraltet, wird nach 1, 2 und dann alle 5 Minuten
    /// gefragt. Erneutes Öffnen beginnt von vorn, eine offene Liste bleibt minütlich.
    func testStaleStateIsAskedForLessAndLess() {
        var throttle = WatchStateRequestThrottle()
        throttle.appBecameActive()
        var sent: [Int] = []
        for second in stride(from: 0, through: 1200, by: 15)
            where throttle.takeRequest(now: now.addingTimeInterval(Double(second)), reachable: true, isListOpen: false, isStale: true) {
            sent.append(second)
        }
        XCTAssertEqual(sent, [0, 60, 180, 480, 780, 1080])

        XCTAssertTrue(throttle.takeRequest(now: now.addingTimeInterval(1215), reachable: true, isListOpen: true, isStale: true))
        throttle.appBecameActive()
        XCTAssertTrue(throttle.takeRequest(now: now.addingTimeInterval(1245), reachable: true, isListOpen: false, isStale: true))
        XCTAssertTrue(throttle.takeRequest(now: now.addingTimeInterval(1305), reachable: true, isListOpen: false, isStale: true))
    }

    /// Kommen Anfragen nicht an, werden die Versuche seltener, bis das iPhone wieder antwortet.
    func testFailedRequestsBackOffUntilAStateArrives() {
        var throttle = WatchStateRequestThrottle()
        throttle.appBecameActive()
        var sent: [Int] = []
        for second in stride(from: 0, through: 900, by: 15)
            where throttle.takeRequest(now: now.addingTimeInterval(Double(second)), reachable: true, isListOpen: false, isStale: true) {
            sent.append(second)
            throttle.sendingFailed()
        }
        XCTAssertEqual(sent, [0, 30, 90, 210, 510, 810])

        throttle.stateReceived()
        XCTAssertTrue(throttle.takeRequest(now: now.addingTimeInterval(840), reachable: true, isListOpen: false, isStale: false))
    }

    /// Nur die erste Anfrage nach dem Öffnen lässt Apple Health auswerten; kam sie nicht an, die nächste.
    func testOnlyFirstRequestAfterOpeningIsMarkedAsFirst() {
        var throttle = WatchStateRequestThrottle()
        XCTAssertFalse(throttle.isFirstSinceOpening)
        throttle.appBecameActive()
        XCTAssertFalse(throttle.takeRequest(now: now, reachable: false, isListOpen: true, isStale: false))
        XCTAssertTrue(throttle.isFirstSinceOpening)
        XCTAssertTrue(throttle.takeRequest(now: now, reachable: true, isListOpen: true, isStale: false))
        XCTAssertFalse(throttle.isFirstSinceOpening)
        throttle.sendingFailed(wasFirst: true)
        XCTAssertTrue(throttle.isFirstSinceOpening)
    }

    /// Alte Uhr mit neuem iPhone: ohne Zusatz gilt die Anfrage als erste. Neue
    /// Uhr mit altem iPhone: Der bekannte Schlüssel ist immer dabei.
    func testStateRequestMessageWorksAcrossVersions() {
        XCTAssertEqual(WatchHabitMessage.stateRequestIsRepeat([WatchHabitMessage.stateRequestKey: true]), false)
        XCTAssertEqual(WatchHabitMessage.stateRequestIsRepeat(WatchHabitMessage.stateRequest(isRepeat: true)), true)
        XCTAssertEqual(WatchHabitMessage.stateRequestIsRepeat(WatchHabitMessage.stateRequest(isRepeat: false)), false)
        XCTAssertNil(WatchHabitMessage.stateRequestIsRepeat(["andere": true]))
        for isRepeat in [true, false] {
            XCTAssertNotNil(WatchHabitMessage.stateRequest(isRepeat: isRepeat)["stateRequest"])
        }
    }

    func testOnlyTheChangedComplicationReloads() {
        let old = WatchWidgetSnapshot(water: .init(day: now, totalMilliliters: 200), habits: .init(day: now, items: []))
        var new = old
        XCTAssertEqual(WatchWidgetKind.changed(from: old, to: new), [])
        new.water?.totalMilliliters = 400
        XCTAssertEqual(WatchWidgetKind.changed(from: old, to: new), [WatchWidgetKind.water])
        new.habits?.items = [.init(name: "Lesen", isDone: false)]
        XCTAssertEqual(WatchWidgetKind.changed(from: old, to: new), [WatchWidgetKind.water, WatchWidgetKind.habits])
    }
}
