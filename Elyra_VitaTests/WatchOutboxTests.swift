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
}
