import Foundation
import SwiftData
import XCTest
@testable import Elyra_Vita

/// Die Uhr weckt das iPhone im Hintergrund: Es gibt keine Oberfläche, nur
/// `WatchSync` aus dem Start der App.
@MainActor
final class WatchBackgroundTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "WatchBackgroundTests-\(UUID().uuidString)")
    }

    /// Die Container bleiben bis zum Ende des Tests am Leben: Der Connector
    /// hält nur den Kontext, und Aufgaben laufen nach dem Test noch aus.
    private var containers: [ModelContainer] = []

    private func makeContainer() throws -> ModelContainer {
        let container = try AppModelContainer.make(storeURL: nil, inMemory: true)
        containers.append(container)
        return container
    }

    private func settle(while condition: () throws -> Bool) async rethrows {
        for _ in 0..<300 where try condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testStartActivatesSessionBeforeAnyView() throws {
        let transport = FakeWatchTransport()
        let sync = WatchSync(transport: transport, pendingDefaults: defaults)
        sync.start(container: try makeContainer())
        XCTAssertEqual(transport.startCount, 1)
        XCTAssertNotNil(transport.onRequest)
        XCTAssertNotNil(transport.onWaterRequest)
        XCTAssertNotNil(transport.onReady)
        // Zweiter Start ändert nichts.
        sync.start(container: try makeContainer())
        XCTAssertEqual(transport.startCount, 1)
    }

    /// Mehrere Speicherungen kurz hintereinander (wie beim Abgleich je Tabelle)
    /// bauen den Stand für die Uhr nur einmal und senden ihn einmal.
    func testSavesInQuickSuccessionSendOneState() async throws {
        let container = try makeContainer()
        let transport = FakeWatchTransport()
        let sync = WatchSync(transport: transport, pendingDefaults: defaults)
        sync.start(container: container)
        let context = container.mainContext

        for amount in [200, 300, 250] {
            context.insert(WaterEntry(amount: amount))
            try context.save()
        }
        XCTAssertTrue(transport.contexts.isEmpty, "noch nicht gesendet, erst gebündelt")
        await settle(while: { transport.contexts.isEmpty })
        try await Task.sleep(for: WatchSync.pushDelay * 2)
        XCTAssertEqual(transport.contexts.count, 1)
        let water = try XCTUnwrap(WatchWaterMessage.state(from: transport.contexts[0]))
        XCTAssertEqual(water.totalMilliliters, 750)
    }

    func testWaterArrivingBeforeAnyViewIsBookedRepliedAndWrittenToHealth() async throws {
        let container = try makeContainer()
        let transport = FakeWatchTransport()
        let store = FakeWaterStore()
        let sync = WatchSync(
            transport: transport,
            health: WeightHealthWriter(store: nil),
            waterHealth: WaterHealthWriter(store: store),
            pendingDefaults: defaults
        )
        sync.start(container: container)

        let request = WatchWaterRequest(milliliters: 250)
        transport.onWaterRequest?(request)
        await settle(while: { store.samples[request.id] == nil })

        let entries = try container.mainContext.fetch(FetchDescriptor<WaterEntry>())
        XCTAssertEqual(entries.map(\.id), [request.id])
        XCTAssertEqual(store.samples[request.id]?.milliliters, 250)
        let reply = WatchWaterMessage.reply(from: try XCTUnwrap(transport.replies.last))
        XCTAssertEqual(reply?.outcome, .booked)
    }

    func testWeightArrivingBeforeAnyViewIsBookedAndReplied() async throws {
        let container = try makeContainer()
        let transport = FakeWatchTransport()
        let store = FakeBodyMassStore()
        let sync = WatchSync(
            transport: transport,
            health: WeightHealthWriter(store: store),
            waterHealth: WaterHealthWriter(store: nil),
            pendingDefaults: defaults
        )
        sync.start(container: container)

        let request = WatchWeightRequest(kilograms: 74.2)
        transport.onRequest?(request)
        await settle(while: { store.samples[request.id] == nil })

        XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<WeightEntry>()).count, 1)
        XCTAssertEqual(WatchWeightMessage.reply(from: try XCTUnwrap(transport.replies.last))?.outcome, .booked)
    }

    func testReplyGoesOutEvenWhenHealthNeverAnswers() async throws {
        // Health blockiert (zum Beispiel Rechtefrage im Hintergrund): die Uhr
        // bekommt ihre Antwort trotzdem.
        let container = try makeContainer()
        let transport = FakeWatchTransport()
        let connector = WatchConnector(
            transport: transport,
            health: WeightHealthWriter(store: nil),
            waterHealth: WaterHealthWriter(store: HangingWaterStore()),
            pendingDefaults: defaults
        )
        connector.attach(context: container.mainContext)
        let request = WatchWaterRequest(milliliters: 500)
        let task = Task { await connector.process(request) }
        await settle(while: { transport.replies.isEmpty })
        task.cancel()
        XCTAssertEqual(WatchWaterMessage.reply(from: try XCTUnwrap(transport.replies.last))?.outcome, .booked)
    }

    func testFailedHealthWriteIsRetriedLater() async throws {
        let container = try makeContainer()
        let transport = FakeWatchTransport()
        let store = FakeWaterStore()
        store.shouldFail = true
        let connector = WatchConnector(
            transport: transport,
            health: WeightHealthWriter(store: nil),
            waterHealth: WaterHealthWriter(store: store),
            pendingDefaults: defaults
        )
        connector.attach(context: container.mainContext)
        let request = WatchWaterRequest(milliliters: 300)
        await connector.process(request)
        XCTAssertTrue(store.samples.isEmpty)
        XCTAssertTrue(connector.hasPendingHealthWrites)

        store.shouldFail = false
        await connector.retryPendingHealthWrites()
        XCTAssertEqual(store.samples[request.id]?.milliliters, 300)
        XCTAssertFalse(connector.hasPendingHealthWrites)
    }

    func testPendingHealthWriteIsDroppedWhenEntryIsGone() async throws {
        let container = try makeContainer()
        let store = FakeWaterStore()
        store.shouldFail = true
        let connector = WatchConnector(
            transport: FakeWatchTransport(),
            health: WeightHealthWriter(store: nil),
            waterHealth: WaterHealthWriter(store: store),
            pendingDefaults: defaults
        )
        connector.attach(context: container.mainContext)
        let request = WatchWaterRequest(milliliters: 300)
        await connector.process(request)
        let context = container.mainContext
        for entry in try context.fetch(FetchDescriptor<WaterEntry>()) { context.delete(entry) }
        try context.save()

        store.shouldFail = false
        await connector.retryPendingHealthWrites()
        XCTAssertFalse(connector.hasPendingHealthWrites)
        XCTAssertTrue(store.samples.isEmpty)
    }
}

/// Health antwortet nie.
nonisolated final class HangingWaterStore: WaterStoring, @unchecked Sendable {
    func save(id: UUID, milliliters: Double, date: Date, version: Int) async throws {
        try await Task.sleep(for: .seconds(3600))
    }
    func delete(id: UUID) async throws {}
}
