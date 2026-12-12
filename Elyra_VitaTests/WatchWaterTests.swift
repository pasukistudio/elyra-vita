import Foundation
import SwiftData
import XCTest
@testable import Elyra_Vita

/// Merkt sich, was nach Health geschrieben wurde. Gleiche ID ersetzt den Wert.
nonisolated final class FakeWaterStore: WaterStoring, @unchecked Sendable {
    struct Sample: Equatable { var milliliters: Double; var date: Date; var version: Int }
    private let lock = NSLock()
    private var _samples: [UUID: Sample] = [:]
    private var _saveCount = 0
    var shouldFail = false

    struct Failure: Error {}

    var samples: [UUID: Sample] { lock.withLock { _samples } }
    var saveCount: Int { lock.withLock { _saveCount } }

    func save(id: UUID, milliliters: Double, date: Date, version: Int) async throws {
        if shouldFail { throw Failure() }
        lock.withLock {
            _saveCount += 1
            if let old = _samples[id], old.version >= version { return }
            _samples[id] = Sample(milliliters: milliliters, date: date, version: version)
        }
    }

    func delete(id: UUID) async throws {
        if shouldFail { throw Failure() }
        _ = lock.withLock { _samples.removeValue(forKey: id) }
    }
}

@MainActor
final class WatchWaterTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let schema = Schema([WaterEntry.self, WeightEntry.self])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)]
        )
        return ModelContext(container)
    }

    private func entries(_ context: ModelContext) throws -> [WaterEntry] {
        try context.fetch(FetchDescriptor<WaterEntry>())
    }

    // MARK: Wertebereich

    func testValidRangeAndStep() {
        XCTAssertTrue(WatchWaterRequest(milliliters: 50).isValid)
        XCTAssertTrue(WatchWaterRequest(milliliters: 250).isValid)
        XCTAssertTrue(WatchWaterRequest(milliliters: 1000).isValid)
        XCTAssertFalse(WatchWaterRequest(milliliters: 0).isValid)
        XCTAssertFalse(WatchWaterRequest(milliliters: 49).isValid)
        XCTAssertFalse(WatchWaterRequest(milliliters: 1050).isValid)
        XCTAssertFalse(WatchWaterRequest(milliliters: 275).isValid)
        XCTAssertFalse(WatchWaterRequest(milliliters: -250).isValid)
        XCTAssertTrue(WatchWaterRequest(milliliters: WatchWaterRequest.defaultAmount).isValid)
    }

    func testInvalidIsRejectedAndNothingStored() throws {
        let context = try makeContext()
        for value in [0, 20, 275, 1100, -50] {
            let result = WatchWaterIntake.book(WatchWaterRequest(milliliters: value), in: context)
            XCTAssertEqual(result.reply.outcome, .rejected)
            XCTAssertNil(result.entry)
        }
        XCTAssertTrue(try entries(context).isEmpty)
    }

    // MARK: Annahme und Doppelte

    func testBookingUsesIDAndTimeOfTheWatch() throws {
        let context = try makeContext()
        let request = WatchWaterRequest(milliliters: 300, createdAt: Date(timeIntervalSince1970: 1_800_000_000))
        let result = WatchWaterIntake.book(request, in: context)

        XCTAssertEqual(result.reply, WatchWaterReply(id: request.id, outcome: .booked))
        let stored = try XCTUnwrap(try entries(context).first)
        XCTAssertEqual(stored.id, request.id)
        XCTAssertEqual(stored.amount, 300)
        XCTAssertEqual(stored.date, request.createdAt)
    }

    func testSameIDTwiceCreatesOneEntry() throws {
        let context = try makeContext()
        let request = WatchWaterRequest(milliliters: 250)
        XCTAssertEqual(WatchWaterIntake.book(request, in: context).reply.outcome, .booked)
        let second = WatchWaterIntake.book(request, in: context)
        XCTAssertEqual(second.reply.outcome, .duplicate)
        XCTAssertTrue(second.reply.isAccepted)
        XCTAssertNil(second.entry)
        XCTAssertEqual(try entries(context).count, 1)
    }

    func testTodayStateSumsOnlyToday() throws {
        let context = try makeContext()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let calendar = Calendar.current
        XCTAssertEqual(WatchWaterIntake.todayState(in: context, now: now).totalMilliliters, 0)
        context.insert(WaterEntry(date: now, amount: 250))
        context.insert(WaterEntry(date: now.addingTimeInterval(-60), amount: 500))
        context.insert(WaterEntry(date: calendar.date(byAdding: .day, value: -1, to: now) ?? now, amount: 700))
        let state = WatchWaterIntake.todayState(in: context, now: now)
        XCTAssertEqual(state.totalMilliliters, 750)
        XCTAssertEqual(state.day, calendar.startOfDay(for: now))
    }

    func testEntriesFromThePhoneKeepWorking() throws {
        let entry = WaterEntry(date: .now, amount: 200)
        XCTAssertEqual(entry.amount, 200)
        XCTAssertNotEqual(entry.id, WaterEntry(date: .now, amount: 200).id)
    }

    // MARK: Nachrichten

    func testMessagesRoundTrip() throws {
        let request = WatchWaterRequest(milliliters: 400, createdAt: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(WatchWaterMessage.request(from: try WatchWaterMessage.userInfo(for: request)), request)
        let reply = WatchWaterReply(id: request.id, outcome: .duplicate)
        XCTAssertEqual(WatchWaterMessage.reply(from: try WatchWaterMessage.userInfo(for: reply)), reply)
        let state = WatchWaterState(totalMilliliters: 1250, day: request.createdAt)
        XCTAssertEqual(WatchWaterMessage.state(from: try WatchWaterMessage.context(for: state)), state)
        XCTAssertNil(WatchWaterMessage.request(from: ["other": 1]))
        // Gewicht und Wasser stören sich nicht.
        let weight = try WatchWeightMessage.userInfo(for: WatchWeightRequest(kilograms: 70))
        XCTAssertNil(WatchWaterMessage.request(from: weight))
        XCTAssertNil(WatchWeightMessage.request(from: try WatchWaterMessage.userInfo(for: request)))
    }

    // MARK: Connector

    func testConnectorBooksWritesHealthRepliesAndPushesState() async throws {
        let context = try makeContext()
        let transport = FakeWatchTransport()
        let store = FakeWaterStore()
        let connector = WatchConnector(
            transport: transport,
            health: WeightHealthWriter(store: nil),
            waterHealth: WaterHealthWriter(store: store)
        )
        connector.attach(context: context)

        let request = WatchWaterRequest(milliliters: 500)
        await connector.process(request)

        XCTAssertEqual(try entries(context).count, 1)
        XCTAssertEqual(store.samples[request.id]?.milliliters, 500)
        let reply = WatchWaterMessage.reply(from: try XCTUnwrap(transport.replies.last))
        XCTAssertEqual(reply?.outcome, .booked)
        // Der Context trägt beide Stände zugleich.
        let last = try XCTUnwrap(transport.contexts.last)
        XCTAssertEqual(WatchWaterMessage.state(from: last)?.totalMilliliters, 500)
        XCTAssertNotNil(WatchWeightMessage.state(from: last))
    }

    func testConnectorDuplicateDoesNotWriteHealthTwice() async throws {
        let context = try makeContext()
        let transport = FakeWatchTransport()
        let store = FakeWaterStore()
        let connector = WatchConnector(
            transport: transport,
            health: WeightHealthWriter(store: nil),
            waterHealth: WaterHealthWriter(store: store)
        )
        connector.attach(context: context)

        let request = WatchWaterRequest(milliliters: 250)
        await connector.process(request)
        await connector.process(request)

        XCTAssertEqual(try entries(context).count, 1)
        XCTAssertEqual(store.saveCount, 1)
        XCTAssertEqual(WatchWaterMessage.reply(from: try XCTUnwrap(transport.replies.last))?.outcome, .duplicate)
    }

    func testConnectorKeepsRequestUntilStoreIsKnown() async throws {
        let transport = FakeWatchTransport()
        let connector = WatchConnector(
            transport: transport,
            health: WeightHealthWriter(store: nil),
            waterHealth: WaterHealthWriter(store: nil)
        )
        let request = WatchWaterRequest(milliliters: 250)
        connector.receive(request)
        XCTAssertTrue(transport.replies.isEmpty)

        let context = try makeContext()
        connector.attach(context: context)
        for _ in 0..<50 where try entries(context).isEmpty { await Task.yield() }
        XCTAssertEqual(try entries(context).first?.id, request.id)
    }

    func testStateIsResentWhenOnlyWaterChanged() async throws {
        let context = try makeContext()
        let transport = FakeWatchTransport()
        let connector = WatchConnector(
            transport: transport,
            health: WeightHealthWriter(store: nil),
            waterHealth: WaterHealthWriter(store: nil)
        )
        connector.attach(context: context)
        connector.pushState(force: false)
        let first = transport.contexts.count
        connector.pushState(force: false)
        XCTAssertEqual(transport.contexts.count, first)
        context.insert(WaterEntry(amount: 250))
        connector.pushState(force: false)
        XCTAssertEqual(transport.contexts.count, first + 1)
    }

    // MARK: Rückgängig

    private func makeDefaults() -> UserDefaults {
        let name = "WatchWaterUndoTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testUndoMessageRoundTripAndDoesNotCollide() throws {
        let undo = WatchWaterUndo(id: UUID())
        let info = try WatchWaterMessage.userInfo(for: undo)
        XCTAssertEqual(WatchWaterMessage.undo(from: info), undo)
        XCTAssertNil(WatchWaterMessage.request(from: info))
        XCTAssertNil(WatchWaterMessage.undo(from: try WatchWaterMessage.userInfo(for: WatchWaterRequest(milliliters: 250))))
        let reply = WatchWaterReply(id: undo.id, outcome: .undone)
        XCTAssertEqual(WatchWaterMessage.reply(from: try WatchWaterMessage.userInfo(for: reply)), reply)
        XCTAssertFalse(reply.isAccepted)
    }

    func testUndoDeletesBookedEntryAndIsIdempotent() throws {
        let context = try makeContext()
        let defaults = makeDefaults()
        let request = WatchWaterRequest(milliliters: 250)
        _ = WatchWaterIntake.book(request, in: context, defaults: defaults)
        XCTAssertEqual(try entries(context).count, 1)

        XCTAssertTrue(WatchWaterIntake.undo(WatchWaterUndo(id: request.id), in: context, defaults: defaults))
        XCTAssertTrue(try entries(context).isEmpty)
        XCTAssertFalse(WatchWaterIntake.undo(WatchWaterUndo(id: request.id), in: context, defaults: defaults))
    }

    func testUndoBeforeBookingPreventsLaterBooking() throws {
        let context = try makeContext()
        let defaults = makeDefaults()
        let request = WatchWaterRequest(milliliters: 250)
        XCTAssertFalse(WatchWaterIntake.undo(WatchWaterUndo(id: request.id), in: context, defaults: defaults))

        let result = WatchWaterIntake.book(request, in: context, defaults: defaults)
        XCTAssertEqual(result.reply.outcome, .undone)
        XCTAssertNil(result.entry)
        XCTAssertTrue(try entries(context).isEmpty)
    }

    func testUndoOnlyAffectsItsOwnEntry() throws {
        let context = try makeContext()
        let defaults = makeDefaults()
        let first = WatchWaterRequest(milliliters: 250)
        let second = WatchWaterRequest(milliliters: 500)
        _ = WatchWaterIntake.book(first, in: context, defaults: defaults)
        _ = WatchWaterIntake.book(second, in: context, defaults: defaults)
        _ = WatchWaterIntake.undo(WatchWaterUndo(id: first.id), in: context, defaults: defaults)
        XCTAssertEqual(try entries(context).map(\.id), [second.id])
    }

    func testConnectorUndoRemovesEntryAndHealthSampleAndReplies() async throws {
        let context = try makeContext()
        let transport = FakeWatchTransport()
        let store = FakeWaterStore()
        let defaults = makeDefaults()
        let connector = WatchConnector(
            transport: transport,
            health: WeightHealthWriter(store: nil),
            waterHealth: WaterHealthWriter(store: store),
            pendingDefaults: defaults
        )
        connector.attach(context: context)
        let request = WatchWaterRequest(milliliters: 300)
        await connector.process(request)
        XCTAssertEqual(store.samples.count, 1)

        await connector.process(WatchWaterUndo(id: request.id))
        XCTAssertTrue(try entries(context).isEmpty)
        XCTAssertTrue(store.samples.isEmpty)
        XCTAssertEqual(WatchWaterMessage.reply(from: try XCTUnwrap(transport.replies.last))?.outcome, .undone)
        XCTAssertEqual(WatchWaterMessage.state(from: try XCTUnwrap(transport.contexts.last))?.totalMilliliters, 0)

        // Eine spät eintreffende Wiederholung der Menge bucht nichts mehr.
        await connector.process(request)
        XCTAssertTrue(try entries(context).isEmpty)
        XCTAssertTrue(store.samples.isEmpty)
    }

    func testConnectorUndoWhileStoreUnknownDropsWaitingRequest() async throws {
        let transport = FakeWatchTransport()
        let defaults = makeDefaults()
        let connector = WatchConnector(
            transport: transport,
            health: WeightHealthWriter(store: nil),
            waterHealth: WaterHealthWriter(store: nil),
            pendingDefaults: defaults
        )
        let request = WatchWaterRequest(milliliters: 250)
        connector.receive(request)
        await connector.process(WatchWaterUndo(id: request.id))

        let context = try makeContext()
        connector.attach(context: context)
        for _ in 0..<20 { await Task.yield() }
        XCTAssertTrue(try entries(context).isEmpty)
    }

    // MARK: Stand

    func testStandText() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let now = Date(timeIntervalSince1970: 1_800_000_000) // 2027-01-15 08:00 UTC
        let today = now.addingTimeInterval(-3600 * 1.5)
        let yesterday = now.addingTimeInterval(-86_400)
        XCTAssertEqual(WatchStand.text(today, now: now, calendar: calendar), "Stand: 06:30")
        XCTAssertEqual(WatchStand.text(yesterday, now: now, calendar: calendar), "Stand: 14.01. 08:00")
        XCTAssertEqual(WatchStand.text(nil, now: now, calendar: calendar), "Noch kein Stand vom iPhone")
    }

    // MARK: Health

    func testHealthWriterReplacesAndRemovesByID() async {
        let store = FakeWaterStore()
        let writer = WaterHealthWriter(store: store)
        let id = UUID()
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        await writer.write(id: id, milliliters: 250, date: day, updatedAt: day)
        await writer.write(id: id, milliliters: 300, date: day, updatedAt: day.addingTimeInterval(60))
        XCTAssertEqual(store.samples.count, 1)
        XCTAssertEqual(store.samples[id]?.milliliters, 300)

        await writer.remove(id: id)
        XCTAssertTrue(store.samples.isEmpty)
    }

    func testHealthWriterWritesEntryFromThePhoneApp() async {
        let store = FakeWaterStore()
        let writer = WaterHealthWriter(store: store)
        let entry = WaterEntry(date: .now, amount: 400)
        await writer.write(entry)
        XCTAssertEqual(store.samples[entry.id]?.milliliters, 400)
    }

    func testHealthWriterIgnoresStoreErrors() async {
        let store = FakeWaterStore()
        store.shouldFail = true
        let writer = WaterHealthWriter(store: store)
        await writer.write(id: UUID(), milliliters: 250, date: .now, updatedAt: .now)
        XCTAssertTrue(store.samples.isEmpty)
    }

    func testStateCarriesWaterGoalFromProfile() throws {
        let container = try AppModelContainer.make(storeURL: nil, inMemory: true)
        let context = container.mainContext
        XCTAssertNil(WatchWaterIntake.todayState(in: context).goalMilliliters)
        context.insert(UserSettings(waterGoalML: 3000))
        try context.save()
        XCTAssertEqual(WatchWaterIntake.todayState(in: context).goalMilliliters, 3000)
    }

    func testOlderWaterStateWithoutGoalStillDecodes() throws {
        let json = #"{"totalMilliliters":500,"day":"2026-12-12T00:00:00Z"}"#
        let state = try XCTUnwrap(WatchWaterMessage.state(from: [WatchWaterMessage.stateKey: Data(json.utf8)]))
        XCTAssertNil(state.goalMilliliters)
    }
}
