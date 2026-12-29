import Foundation
import SwiftData
import XCTest
@testable import Elyra_Vita

// MARK: - Ersatz-Speicher und -Transport

/// Merkt sich, was nach Health geschrieben wurde. Gleiche ID ersetzt den Wert.
nonisolated final class FakeBodyMassStore: BodyMassStoring, @unchecked Sendable {
    struct Sample: Equatable { var kilograms: Double; var date: Date; var version: Int }
    private let lock = NSLock()
    private var _samples: [UUID: Sample] = [:]
    private var _saveCount = 0
    var shouldFail = false

    struct Failure: Error {}

    var samples: [UUID: Sample] { lock.withLock { _samples } }
    var saveCount: Int { lock.withLock { _saveCount } }

    func save(id: UUID, kilograms: Double, date: Date, version: Int) async throws {
        if shouldFail { throw Failure() }
        lock.withLock {
            _saveCount += 1
            if let old = _samples[id], old.version >= version { return }
            _samples[id] = Sample(kilograms: kilograms, date: date, version: version)
        }
    }

    func delete(id: UUID) async throws {
        if shouldFail { throw Failure() }
        _ = lock.withLock { _samples.removeValue(forKey: id) }
    }
}

@MainActor
final class FakeWatchTransport: WatchWeightTransport {
    var canSend = true
    var contexts: [[String: Any]] = []
    var replies: [[String: Any]] = []

    func send(context: [String: Any]) throws { contexts.append(context) }
    func send(reply: [String: Any]) { replies.append(reply) }

    var onReady: (() -> Void)?
    var onStateRequest: ((_ isRepeat: Bool) -> Void)?
    var onRequest: ((WatchWeightRequest) -> Void)?
    var onWaterRequest: ((WatchWaterRequest) -> Void)?
    var onWaterUndo: ((WatchWaterUndo) -> Void)?
    var onHabitRequest: ((WatchHabitRequest) -> Void)?
    var onListRequest: ((WatchListToggle) -> Void)?
    var onChoreRequest: ((WatchChoreRequest) -> Void)?
    var onChoreUndo: ((WatchChoreUndo) -> Void)?
    var startCount = 0
    func start() { startCount += 1 }
}

// MARK: - WatchWeightTests

@MainActor
final class WatchWeightTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let container = try TestStore.inMemory()
        return ModelContext(container)
    }

    private func entries(_ context: ModelContext) throws -> [WeightEntry] {
        try context.fetch(FetchDescriptor<WeightEntry>())
    }

    // MARK: Wertebereich

    func testValidRangeAndStep() {
        XCTAssertTrue(WatchWeightRequest(kilograms: 30).isValid)
        XCTAssertTrue(WatchWeightRequest(kilograms: 250).isValid)
        XCTAssertTrue(WatchWeightRequest(kilograms: 72.4).isValid)
        XCTAssertFalse(WatchWeightRequest(kilograms: 29.9).isValid)
        XCTAssertFalse(WatchWeightRequest(kilograms: 250.1).isValid)
        XCTAssertFalse(WatchWeightRequest(kilograms: 72.45).isValid)
        XCTAssertFalse(WatchWeightRequest(kilograms: .nan).isValid)
        XCTAssertFalse(WatchWeightRequest(kilograms: .infinity).isValid)
    }

    func testOutOfRangeIsRejectedAndNothingStored() throws {
        let context = try makeContext()
        for value in [0.0, 10, 29.9, 251, -5] {
            let result = WatchWeightIntake.book(WatchWeightRequest(kilograms: value), in: context)
            XCTAssertEqual(result.reply?.outcome, .rejected)
            XCTAssertNil(result.entry)
        }
        XCTAssertTrue(try entries(context).isEmpty)
    }

    // MARK: Annahme und Doppelte

    /// Zeitpunkt in der Vergangenheit: Zukünftige Zeiten setzt das iPhone auf jetzt (`BookingLimit`).
    func testBookingUsesIDAndTimeOfTheWatch() throws {
        let context = try makeContext()
        let request = WatchWeightRequest(kilograms: 71.3, createdAt: Date(timeIntervalSince1970: 1_760_000_000))
        let result = WatchWeightIntake.book(request, in: context)

        XCTAssertEqual(result.reply, WatchWeightReply(id: request.id, outcome: .booked))
        let stored = try XCTUnwrap(try entries(context).first)
        XCTAssertEqual(stored.id, request.id)
        XCTAssertEqual(stored.weightKilograms, 71.3, accuracy: 0.0001)
        XCTAssertEqual(stored.date, request.createdAt)
    }

    func testSameIDTwiceCreatesOneEntry() throws {
        let context = try makeContext()
        let request = WatchWeightRequest(kilograms: 80.0)
        XCTAssertEqual(WatchWeightIntake.book(request, in: context).reply?.outcome, .booked)
        let second = WatchWeightIntake.book(request, in: context)
        XCTAssertEqual(second.reply?.outcome, .duplicate)
        XCTAssertTrue(second.reply?.isAccepted == true)
        XCTAssertNil(second.entry)
        XCTAssertEqual(try entries(context).count, 1)
    }

    func testLatestStateUsesNewestDate() throws {
        let context = try makeContext()
        XCTAssertEqual(WatchWeightIntake.latestState(in: context), WatchWeightState(kilograms: nil, date: nil))
        let older = Date(timeIntervalSince1970: 1_700_000_000)
        let newer = Date(timeIntervalSince1970: 1_800_000_000)
        context.insert(WeightEntry(date: newer, weightKilograms: 70))
        context.insert(WeightEntry(date: older, weightKilograms: 90))
        let state = WatchWeightIntake.latestState(in: context)
        XCTAssertEqual(state.kilograms, 70)
        XCTAssertEqual(state.date, newer)
    }

    // MARK: Nachrichten

    func testMessagesRoundTrip() throws {
        let request = WatchWeightRequest(kilograms: 68.9, createdAt: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(WatchWeightMessage.request(from: try WatchWeightMessage.userInfo(for: request)), request)
        let reply = WatchWeightReply(id: request.id, outcome: .duplicate)
        XCTAssertEqual(WatchWeightMessage.reply(from: try WatchWeightMessage.userInfo(for: reply)), reply)
        let state = WatchWeightState(kilograms: 68.9, date: request.createdAt)
        XCTAssertEqual(WatchWeightMessage.state(from: try WatchWeightMessage.context(for: state)), state)
        XCTAssertNil(WatchWeightMessage.request(from: ["other": 1]))
    }

    // MARK: Connector

    func testConnectorBooksWritesHealthRepliesAndPushesState() async throws {
        let context = try makeContext()
        let transport = FakeWatchTransport()
        let store = FakeBodyMassStore()
        let connector = WatchConnector(transport: transport, health: WeightHealthWriter(store: store))
        connector.attach(context: context)

        let request = WatchWeightRequest(kilograms: 75.5)
        await connector.process(request)

        XCTAssertEqual(try entries(context).count, 1)
        XCTAssertEqual(store.samples[request.id]?.kilograms, 75.5)
        let reply = WatchWeightMessage.reply(from: try XCTUnwrap(transport.replies.last))
        XCTAssertEqual(reply?.outcome, .booked)
        let state = WatchWeightMessage.state(from: try XCTUnwrap(transport.contexts.last))
        XCTAssertEqual(state?.kilograms, 75.5)
    }

    func testConnectorDuplicateDoesNotWriteHealthTwice() async throws {
        let context = try makeContext()
        let transport = FakeWatchTransport()
        let store = FakeBodyMassStore()
        let connector = WatchConnector(transport: transport, health: WeightHealthWriter(store: store))
        connector.attach(context: context)

        let request = WatchWeightRequest(kilograms: 75.5)
        await connector.process(request)
        await connector.process(request)

        XCTAssertEqual(try entries(context).count, 1)
        XCTAssertEqual(store.saveCount, 1)
        XCTAssertEqual(WatchWeightMessage.reply(from: try XCTUnwrap(transport.replies.last))?.outcome, .duplicate)
    }

    func testConnectorKeepsRequestUntilStoreIsKnown() async throws {
        let transport = FakeWatchTransport()
        let store = FakeBodyMassStore()
        let connector = WatchConnector(transport: transport, health: WeightHealthWriter(store: store))
        let request = WatchWeightRequest(kilograms: 70)
        connector.receive(request)
        XCTAssertTrue(transport.replies.isEmpty)

        let context = try makeContext()
        connector.attach(context: context)
        for _ in 0..<50 where try entries(context).isEmpty { await Task.yield() }
        XCTAssertEqual(try entries(context).first?.id, request.id)
    }

    func testStateIsOnlySentWhenChanged() async throws {
        let context = try makeContext()
        let transport = FakeWatchTransport()
        let connector = WatchConnector(transport: transport, health: WeightHealthWriter(store: nil))
        connector.attach(context: context)
        connector.pushState(force: false)
        let first = transport.contexts.count
        connector.pushState(force: false)
        XCTAssertEqual(transport.contexts.count, first)
        connector.pushState(force: true)
        XCTAssertEqual(transport.contexts.count, first + 1)
    }

    // MARK: Health

    func testHealthWriterReplacesAndRemovesByID() async {
        let store = FakeBodyMassStore()
        let writer = WeightHealthWriter(store: store)
        let id = UUID()
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        await writer.write(id: id, kilograms: 80, date: day, updatedAt: day)
        await writer.write(id: id, kilograms: 79.2, date: day, updatedAt: day.addingTimeInterval(60))
        XCTAssertEqual(store.samples.count, 1)
        XCTAssertEqual(store.samples[id]?.kilograms, 79.2)

        await writer.remove(id: id)
        XCTAssertTrue(store.samples.isEmpty)
    }

    func testHealthWriterIgnoresStoreErrors() async {
        let store = FakeBodyMassStore()
        store.shouldFail = true
        let writer = WeightHealthWriter(store: store)
        await writer.write(id: UUID(), kilograms: 80, date: .now, updatedAt: .now)
        XCTAssertTrue(store.samples.isEmpty)
    }

    func testVersionGrowsWithUpdateTime() {
        let early = WeightHealthWriter.version(for: Date(timeIntervalSince1970: 1_800_000_000))
        let late = WeightHealthWriter.version(for: Date(timeIntervalSince1970: 1_800_000_001))
        XCTAssertLessThan(early, late)
    }
}
