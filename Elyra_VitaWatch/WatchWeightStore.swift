import Foundation
import Observation
import WatchConnectivity
import WatchKit

/// Ein Eintrag, den das iPhone noch nicht bestätigt hat.
struct PendingWeight: Codable, Equatable, Identifiable {
    var request: WatchWeightRequest
    /// Wann er zuletzt an das iPhone gegeben wurde.
    var sentAt: Date?

    var id: UUID { request.id }
}

/// Hält die Warteschlange der Uhr und den letzten Stand vom iPhone. Die Uhr
/// hat kein Konto: sie schickt nur an das iPhone und wartet auf dessen Antwort.
@Observable
final class WatchWeightStore: NSObject, WCSessionDelegate {
    private static let queueKey = "watch.weightQueue"
    private static let stateKey = "watch.weightState"
    private static let receivedKey = "watch.lastReceivedAt"
    /// Nach so vielen Sekunden ohne Antwort geht ein Eintrag noch einmal raus
    /// (das iPhone erkennt die ID).
    private static let resendAfter: TimeInterval = 300

    /// Einträge ohne Bestätigung des iPhones.
    private(set) var queue: [PendingWeight] = []
    /// Letzter Wert und Datum, wie das iPhone sie schickte.
    private(set) var state = WatchWeightState(kilograms: nil, date: nil)
    /// Der zuletzt gespeicherte Eintrag, für die Rückmeldung.
    private(set) var lastSavedID: UUID?
    /// Das iPhone hat den zuletzt gespeicherten Eintrag bestätigt.
    private(set) var lastSavedConfirmed = false
    /// Das iPhone hat einen Eintrag abgelehnt.
    var showsRejection = false
    /// Wasser nutzt dieselbe Sitzung zum iPhone.
    /// Wann die Uhr zuletzt einen Stand vom iPhone bekam.
    private(set) var lastReceivedAt: Date? = UserDefaults.standard.object(forKey: "watch.lastReceivedAt") as? Date
    let water = WatchWaterStore()
    let habits = WatchHabitStore()
    let lists = WatchListStore()

    override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: Self.queueKey),
           let stored = try? JSONDecoder().decode([PendingWeight].self, from: data) {
            queue = stored
        }
        if let data = UserDefaults.standard.data(forKey: Self.stateKey),
           let stored = try? JSONDecoder().decode(WatchWeightState.self, from: data) {
            state = stored
        }
    }

    // MARK: - Start der Crown

    /// Das letzte Gewicht, sonst ein Mittelwert.
    var startValue: Double {
        state.kilograms.map(WatchWeightRequest.rounded) ?? 70
    }

    var isWaiting: Bool {
        guard let lastSavedID else { return false }
        return queue.contains { $0.id == lastSavedID }
    }

    // MARK: - Speichern

    /// Legt den Eintrag in die Warteschlange und schickt ihn ans iPhone.
    func save(kilograms: Double) {
        let request = WatchWeightRequest(kilograms: WatchWeightRequest.rounded(kilograms))
        guard request.isValid else { return }
        showsRejection = false
        queue.append(PendingWeight(request: request, sentAt: nil))
        lastSavedID = request.id
        lastSavedConfirmed = false
        persistQueue()
        flush()
    }

    /// Schickt alles, was noch nicht raus ist oder zu lange ohne Antwort.
    /// `transferUserInfo` wartet auf der Uhr, bis das iPhone erreichbar ist.
    func flush() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let now = Date()
        for index in queue.indices {
            let sentAt = queue[index].sentAt
            if let sentAt, now.timeIntervalSince(sentAt) < Self.resendAfter { continue }
            guard let info = try? WatchWeightMessage.userInfo(for: queue[index].request) else { continue }
            WCSession.default.transferUserInfo(info)
            // Ist das iPhone erreichbar, weckt eine direkte Nachricht die App auch im
            // Hintergrund sofort. Die ID macht die doppelte Zustellung unschädlich.
            if WCSession.default.isReachable {
                WCSession.default.sendMessage(info, replyHandler: nil, errorHandler: nil)
            }
            queue[index].sentAt = now
        }
        persistQueue()
        water.flush()
        habits.flush()
        lists.flush()
    }

    // MARK: - Antworten

    private func handle(_ reply: WatchWeightReply) {
        guard queue.contains(where: { $0.id == reply.id }) else { return }
        queue.removeAll { $0.id == reply.id }
        persistQueue()
        if reply.isAccepted {
            if reply.id == lastSavedID {
                lastSavedConfirmed = true
                WKInterfaceDevice.current().play(.success)
            }
        } else {
            if reply.id == lastSavedID { lastSavedID = nil }
            showsRejection = true
            WKInterfaceDevice.current().play(.failure)
        }
    }

    private func apply(state received: WatchWeightState) {
        state = received
        if let data = try? JSONEncoder().encode(received) {
            UserDefaults.standard.set(data, forKey: Self.stateKey)
        }
    }

    private func markReceived() {
        let now = Date()
        lastReceivedAt = now
        UserDefaults.standard.set(now, forKey: Self.receivedKey)
    }

    private func persistQueue() {
        if let data = try? JSONEncoder().encode(queue) {
            UserDefaults.standard.set(data, forKey: Self.queueKey)
        }
    }

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    // MARK: - WCSessionDelegate

    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        guard activationState == .activated else { return }
        let received = WatchWeightMessage.state(from: session.receivedApplicationContext)
        let receivedWater = WatchWaterMessage.state(from: session.receivedApplicationContext)
        let receivedHabits = WatchHabitMessage.state(from: session.receivedApplicationContext)
        let receivedLists = WatchListMessage.state(from: session.receivedApplicationContext)
        Task { @MainActor in
            if let received { self.apply(state: received) }
            if let receivedWater { self.water.apply(state: receivedWater) }
            if let receivedHabits { self.habits.apply(state: receivedHabits) }
            if let receivedLists { self.lists.apply(state: receivedLists) }
            self.flush()
        }
    }

    nonisolated func session(
        _ session: WCSession,
        didFinish userInfoTransfer: WCSessionUserInfoTransfer,
        error: Error?
    ) {
        guard error != nil, let request = WatchHabitMessage.request(from: userInfoTransfer.userInfo) else { return }
        Task { @MainActor in self.habits.transferFailed(request) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if let reply = WatchWeightMessage.reply(from: userInfo) {
            Task { @MainActor in self.handle(reply) }
        }
        if let reply = WatchWaterMessage.reply(from: userInfo) {
            Task { @MainActor in self.water.handle(reply) }
        }
    }

    nonisolated func session(
        _ session: WCSession,
        didReceiveApplicationContext applicationContext: [String: Any]
    ) {
        Task { @MainActor in self.markReceived() }
        if let received = WatchWeightMessage.state(from: applicationContext) {
            Task { @MainActor in self.apply(state: received) }
        }
        if let received = WatchWaterMessage.state(from: applicationContext) {
            Task { @MainActor in self.water.apply(state: received) }
        }
        if let received = WatchHabitMessage.state(from: applicationContext) {
            Task { @MainActor in self.habits.apply(state: received) }
        }
        if let received = WatchListMessage.state(from: applicationContext) {
            Task { @MainActor in self.lists.apply(state: received) }
        }
    }
}
