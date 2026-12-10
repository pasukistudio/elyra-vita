import Foundation
import Observation
import WatchConnectivity
import WatchKit

/// Eine Wassermenge, die das iPhone noch nicht bestätigt hat.
struct PendingWater: Codable, Equatable, Identifiable {
    var request: WatchWaterRequest
    /// Wann sie zuletzt an das iPhone gegeben wurde.
    var sentAt: Date?

    var id: UUID { request.id }
}

/// Warteschlange und Tagessumme für Wasser. Die Sitzung zum iPhone gehört
/// `WatchWeightStore`; er reicht Wasser-Nachrichten hierher weiter.
@Observable
final class WatchWaterStore {
    private static let queueKey = "watch.waterQueue"
    private static let stateKey = "watch.waterState"
    private static let resendAfter: TimeInterval = 300

    private(set) var queue: [PendingWater] = []
    private(set) var state: WatchWaterState?
    private(set) var lastSavedID: UUID?
    private(set) var lastSavedConfirmed = false
    var showsRejection = false

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.queueKey),
           let stored = try? JSONDecoder().decode([PendingWater].self, from: data) {
            queue = stored
        }
        if let data = UserDefaults.standard.data(forKey: Self.stateKey),
           let stored = try? JSONDecoder().decode(WatchWaterState.self, from: data) {
            state = stored
        }
    }

    /// Summe von heute; ein alter Stand zählt nicht.
    var todayMilliliters: Int {
        guard let state, Calendar.current.isDateInToday(state.day) else { return 0 }
        return state.totalMilliliters
    }

    // MARK: - Speichern

    func save(milliliters: Int) {
        let request = WatchWaterRequest(milliliters: milliliters)
        guard request.isValid else { return }
        showsRejection = false
        queue.append(PendingWater(request: request, sentAt: nil))
        lastSavedID = request.id
        lastSavedConfirmed = false
        persistQueue()
        flush()
    }

    /// Schickt alles, was noch nicht raus ist oder zu lange ohne Antwort.
    func flush() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let now = Date()
        for index in queue.indices {
            if let sentAt = queue[index].sentAt, now.timeIntervalSince(sentAt) < Self.resendAfter { continue }
            guard let info = try? WatchWaterMessage.userInfo(for: queue[index].request) else { continue }
            WCSession.default.transferUserInfo(info)
            // Ist das iPhone erreichbar, weckt eine direkte Nachricht die App auch im
            // Hintergrund sofort. Die ID macht die doppelte Zustellung unschädlich.
            if WCSession.default.isReachable {
                WCSession.default.sendMessage(info, replyHandler: nil, errorHandler: nil)
            }
            queue[index].sentAt = now
        }
        persistQueue()
    }

    // MARK: - Antworten

    func handle(_ reply: WatchWaterReply) {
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

    func apply(state received: WatchWaterState) {
        state = received
        if let data = try? JSONEncoder().encode(received) {
            UserDefaults.standard.set(data, forKey: Self.stateKey)
        }
    }

    private func persistQueue() {
        if let data = try? JSONEncoder().encode(queue) {
            UserDefaults.standard.set(data, forKey: Self.queueKey)
        }
    }
}
