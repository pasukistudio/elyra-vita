import Foundation
import OSLog
import SwiftData
import SwiftUI
import WatchConnectivity

// MARK: - Transport

/// Weg zur Uhr. Hinter einem Protokoll, damit sich die Regeln des
/// Connectors ohne gekoppelte Uhr testen lassen.
@MainActor
protocol WatchWeightTransport: AnyObject {
    /// Eine Uhr ist gekoppelt, die App darauf installiert und die Sitzung aktiv.
    var canSend: Bool { get }
    func send(context: [String: Any]) throws
    /// Antwort auf einen Eintrag der Uhr (garantierte Zustellung).
    func send(reply: [String: Any])
}

// MARK: - WatchConnector

/// Nimmt Gewichte und Wasser von der Uhr an, schreibt sie nach Apple Health und schickt
/// der Uhr den letzten Stand.
@MainActor
final class WatchConnector {
    private let transport: WatchWeightTransport
    private let health: WeightHealthWriter
    private let waterHealth: WaterHealthWriter
    private let logger = Logger(subsystem: "de.pasukistudio.elyra-vita", category: "WatchWeight")

    private var context: ModelContext?
    private var waiting: [WatchWeightRequest] = []
    private var waitingWater: [WatchWaterRequest] = []
    private var lastSentState: WatchWeightState?
    private var lastSentWaterState: WatchWaterState?

    init(
        transport: WatchWeightTransport,
        health: WeightHealthWriter? = nil,
        waterHealth: WaterHealthWriter? = nil
    ) {
        self.transport = transport
        self.health = health ?? .shared
        self.waterHealth = waterHealth ?? .shared
    }

    /// Der Speicher ist bekannt: Wartendes buchen, Stand senden.
    func attach(context: ModelContext) {
        self.context = context
        let requests = waiting
        waiting = []
        let waterRequests = waitingWater
        waitingWater = []
        Task {
            for request in requests { await process(request) }
            for request in waterRequests { await process(request) }
            pushState(force: false)
        }
    }

    /// Eine Nachricht der Uhr ist da. Ohne Speicher wartet sie.
    func receive(_ request: WatchWeightRequest) {
        guard context != nil else {
            waiting.append(request)
            return
        }
        Task { await process(request) }
    }

    /// Eine Wassermenge der Uhr ist da. Ohne Speicher wartet sie.
    func receive(_ request: WatchWaterRequest) {
        guard context != nil else {
            waitingWater.append(request)
            return
        }
        Task { await process(request) }
    }

    /// Prüft und bucht eine Wassermenge, schreibt nach Health und antwortet.
    func process(_ request: WatchWaterRequest) async {
        guard let context else {
            waitingWater.append(request)
            return
        }
        let result = WatchWaterIntake.book(request, in: context)
        if let entry = result.entry {
            await waterHealth.write(entry)
        }
        if let info = try? WatchWaterMessage.userInfo(for: result.reply) {
            transport.send(reply: info)
        }
        pushState(force: false)
    }

    /// Prüft und bucht, schreibt nach Health und antwortet der Uhr.
    func process(_ request: WatchWeightRequest) async {
        guard let context else {
            waiting.append(request)
            return
        }
        let result = WatchWeightIntake.book(request, in: context)
        if let entry = result.entry {
            await health.write(entry)
        }
        if let info = try? WatchWeightMessage.userInfo(for: result.reply) {
            transport.send(reply: info)
        }
        pushState(force: false)
    }

    /// Schickt den letzten Wert und das Datum, wenn sie sich geändert haben.
    func pushState(force: Bool) {
        guard let context, transport.canSend else { return }
        let state = WatchWeightIntake.latestState(in: context)
        let waterState = WatchWaterIntake.todayState(in: context)
        if !force, state == lastSentState, waterState == lastSentWaterState { return }
        do {
            // Der Application Context ersetzt den früheren ganz: beide
            // Stände gehören in dieselbe Nachricht.
            var info = try WatchWeightMessage.context(for: state)
            info.merge(try WatchWaterMessage.context(for: waterState)) { first, _ in first }
            try transport.send(context: info)
            lastSentState = state
            lastSentWaterState = waterState
        } catch {
            logger.error("Stand nicht an die Uhr gesendet: \(error.localizedDescription)")
        }
    }
}

// MARK: - WatchConnectivity

/// Die echte Sitzung zur Uhr.
@MainActor
final class WCSessionWeightTransport: NSObject, WatchWeightTransport, WCSessionDelegate {
    /// Die Sitzung ist bereit oder der Koppelstatus hat sich geändert.
    var onReady: (() -> Void)?
    var onRequest: ((WatchWeightRequest) -> Void)?
    var onWaterRequest: ((WatchWaterRequest) -> Void)?

    private var session: WCSession? {
        WCSession.isSupported() ? WCSession.default : nil
    }

    func start() {
        guard let session else { return }
        session.delegate = self
        session.activate()
    }

    var canSend: Bool {
        guard let session else { return false }
        #if targetEnvironment(simulator)
        // Im Simulator meldet die Kopplung die Uhr-App oft nicht als installiert.
        return session.activationState == .activated
        #else
        return session.activationState == .activated
            && session.isPaired
            && session.isWatchAppInstalled
        #endif
    }

    func send(context: [String: Any]) throws {
        try session?.updateApplicationContext(context)
    }

    func send(reply: [String: Any]) {
        session?.transferUserInfo(reply)
    }

    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        guard activationState == .activated else { return }
        Task { @MainActor in self.onReady?() }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.onReady?() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if let request = WatchWeightMessage.request(from: userInfo) {
            Task { @MainActor in self.onRequest?(request) }
        }
        if let request = WatchWaterMessage.request(from: userInfo) {
            Task { @MainActor in self.onWaterRequest?(request) }
        }
    }

    nonisolated func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any]
    ) {
        if let request = WatchWeightMessage.request(from: message) {
            Task { @MainActor in self.onRequest?(request) }
        }
        if let request = WatchWaterMessage.request(from: message) {
            Task { @MainActor in self.onWaterRequest?(request) }
        }
    }
}

// MARK: - SwiftUI

/// Hält die Uhr auf dem Stand des iPhones: beim Start, nach jedem Speichern
/// und wenn die App aktiv wird.
private struct WatchConnectorModifier: ViewModifier {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = WatchConnectorModel()

    func body(content: Content) -> some View {
        content
            .task { model.start(context: modelContext) }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { model.connector.pushState(force: false) }
            }
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in
                model.connector.pushState(force: false)
            }
    }
}

@MainActor
private final class WatchConnectorModel {
    let transport = WCSessionWeightTransport()
    let connector: WatchConnector
    private var started = false

    init() {
        connector = WatchConnector(transport: transport)
    }

    func start(context: ModelContext) {
        guard !started, !HealthKitService.isDisabledForCurrentProcess else { return }
        started = true
        transport.onRequest = { [connector] request in connector.receive(request) }
        transport.onWaterRequest = { [connector] request in connector.receive(request) }
        transport.onReady = { [connector] in connector.pushState(force: true) }
        connector.attach(context: context)
        transport.start()
    }
}

extension View {
    /// Nimmt Gewichte von der Uhr an und schickt ihr den letzten Stand.
    func syncsWithWatch() -> some View {
        modifier(WatchConnectorModifier())
    }
}
