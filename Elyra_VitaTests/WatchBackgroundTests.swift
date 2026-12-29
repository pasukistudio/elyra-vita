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

    // MARK: - Die Uhr fragt nach dem Stand

    /// Erst der Stand des iPhones, dann genau ein Abgleich; was er bringt, geht
    /// als weiterer Stand hinterher.
    func testStateRequestSendsLocalStateThenSyncsOnceAndSendsNewItems() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let list = ShoppingList(name: "Einkauf")
        context.insert(list)
        context.insert(ShoppingListItem(listID: list.id, name: "Milch"))
        try context.save()

        let transport = FakeWatchTransport()
        var statesBeforeSync: [Int] = []
        var habitChecks = 0
        let sync = WatchSync(
            transport: transport,
            pendingDefaults: defaults,
            syncLists: {
                statesBeforeSync.append(transport.contexts.count)
                // Ein anderes Gerät hat etwas eingetragen.
                context.insert(ShoppingListItem(listID: list.id, name: "Brot"))
                try? context.save()
            },
            checkHabits: { habitChecks += 1 }
        )
        sync.start(container: container)
        await settle(while: { transport.contexts.isEmpty })
        let before = transport.contexts.count

        transport.onStateRequest?(false)
        await settle(while: { transport.contexts.count < before + 2 })
        try await Task.sleep(for: WatchSync.pushDelay * 2)

        XCTAssertEqual(statesBeforeSync, [before + 1], "ein Abgleich, erst nach dem hiesigen Stand")
        XCTAssertEqual(habitChecks, 1)
        XCTAssertEqual(transport.contexts.count, before + 2)
        XCTAssertEqual(try itemNames(in: transport.contexts[before]), ["Milch"])
        XCTAssertEqual(try itemNames(in: XCTUnwrap(transport.contexts.last)), ["Brot", "Milch"])
    }

    /// Wiederholungen bei offener Uhr-App gleichen ab, ohne Health auszuwerten.
    /// Wird die App währenddessen neu geöffnet, folgt die Auswertung noch.
    func testRepeatedStateRequestSkipsHealth() async throws {
        let transport = FakeWatchTransport()
        var syncs = 0
        var habitChecks = 0
        var isBlocked = false
        let connector = WatchConnector(
            transport: transport,
            pendingDefaults: defaults,
            syncLists: {
                syncs += 1
                while isBlocked { try? await Task.sleep(for: .milliseconds(5)) }
            },
            checkHabits: { habitChecks += 1 }
        )
        connector.attach(context: try makeContainer().mainContext)

        await connector.processStateRequest()
        await connector.processStateRequest(isRepeat: true)
        XCTAssertEqual(syncs, 2)
        XCTAssertEqual(habitChecks, 1)

        isBlocked = true
        let repeated = Task { await connector.processStateRequest(isRepeat: true) }
        await settle(while: { syncs < 3 })
        let opened = Task { await connector.processStateRequest() }
        try await Task.sleep(for: .milliseconds(30))
        isBlocked = false
        await repeated.value
        await opened.value
        XCTAssertEqual(syncs, 3)
        XCTAssertEqual(habitChecks, 2)
    }

    /// Start und Koppeln senden nur den Stand, ohne Server und Health.
    func testSessionReadyAloneDoesNotSync() async throws {
        let transport = FakeWatchTransport()
        var syncs = 0
        var habitChecks = 0
        let sync = WatchSync(
            transport: transport, pendingDefaults: defaults,
            syncLists: { syncs += 1 }, checkHabits: { habitChecks += 1 }
        )
        sync.start(container: try makeContainer())
        await settle(while: { transport.contexts.isEmpty })
        let before = transport.contexts.count
        transport.onReady?()
        await settle(while: { transport.contexts.count == before })
        try await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(transport.contexts.count, before + 1)
        XCTAssertEqual(syncs, 0)
        XCTAssertEqual(habitChecks, 0)
    }

    /// Fragt die Uhr während des Abgleichs noch einmal, folgt kein zweiter; der
    /// Stand geht trotzdem raus. Nach dem Ende löst eine Anfrage wieder einen aus.
    func testStateRequestDuringRunningSyncDoesNotSyncTwice() async throws {
        let transport = FakeWatchTransport()
        var syncs = 0
        var isBlocked = true
        let connector = WatchConnector(
            transport: transport,
            pendingDefaults: defaults,
            syncLists: {
                syncs += 1
                while isBlocked { try? await Task.sleep(for: .milliseconds(5)) }
            },
            checkHabits: {}
        )
        connector.attach(context: try makeContainer().mainContext)
        await settle(while: { transport.contexts.isEmpty })

        let first = Task { await connector.processStateRequest() }
        await settle(while: { syncs == 0 })
        let before = transport.contexts.count
        var secondEnded = false
        let second = Task {
            await connector.processStateRequest()
            secondEnded = true
        }
        await settle(while: { transport.contexts.count == before })
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(transport.contexts.count, before + 1)
        XCTAssertFalse(secondEnded, "wartet auf den laufenden Abgleich")

        isBlocked = false
        await first.value
        await second.value
        XCTAssertEqual(syncs, 1)

        await connector.processStateRequest()
        XCTAssertEqual(syncs, 2)
    }

    /// Warten auf einen schon laufenden Abgleich: bis zum Ende, höchstens bis zur Grenze.
    func testWaitForEndStopsWithTheRunOrAtTheLimit() async {
        var checks = 0
        let ended = await SyncCoordinator.waitForEnd(limit: .seconds(5), interval: .milliseconds(1)) {
            checks += 1
            return checks < 4
        }
        XCTAssertTrue(ended)
        XCTAssertEqual(checks, 4)

        let endless = await SyncCoordinator.waitForEnd(limit: .milliseconds(20), interval: .milliseconds(1)) { true }
        XCTAssertFalse(endless)
    }

    private func itemNames(in context: [String: Any]) throws -> [String] {
        let state = try XCTUnwrap(WatchListMessage.state(from: context))
        return state.shopping.flatMap(\.items).map(\.title).sorted()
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
