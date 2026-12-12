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

/// Ein „Rückgängig", das das iPhone noch nicht bestätigt hat.
struct PendingWaterUndo: Codable, Equatable, Identifiable {
    var undo: WatchWaterUndo
    var sentAt: Date?
    var createdAt = Date()

    var id: UUID { undo.id }
}

/// Warteschlange und Tagessumme für Wasser. Die Sitzung zum iPhone gehört
/// `WatchWeightStore`; er reicht Wasser-Nachrichten hierher weiter.
@Observable
final class WatchWaterStore {
    private static let queueKey = "watch.waterQueue"
    private static let stateKey = "watch.waterState"
    private static let undoKey = "watch.waterUndoQueue"
    /// So lange wird ein unbestätigtes „Rückgängig" noch wiederholt.
    private static let undoLifetime: TimeInterval = 86_400
    private static let resendAfter: TimeInterval = 300

    private(set) var queue: [PendingWater] = []
    private(set) var undoQueue: [PendingWaterUndo] = []
    private(set) var state: WatchWaterState?
    private(set) var lastSavedID: UUID?
    private(set) var lastSavedConfirmed = false
    var showsRejection = false

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.queueKey),
           let stored = try? JSONDecoder().decode([PendingWater].self, from: data) {
            queue = stored
        }
        if let data = UserDefaults.standard.data(forKey: Self.undoKey),
           let stored = try? JSONDecoder().decode([PendingWaterUndo].self, from: data) {
            undoQueue = stored.filter { Date().timeIntervalSince($0.createdAt) < Self.undoLifetime }
        }
        if let data = UserDefaults.standard.data(forKey: Self.stateKey),
           let stored = try? JSONDecoder().decode(WatchWaterState.self, from: data) {
            state = stored
        }
        publishWidgets()
    }

    /// Summe von heute; ein alter Stand zählt nicht.
    var todayMilliliters: Int {
        guard let state, Calendar.current.isDateInToday(state.day) else { return 0 }
        return state.totalMilliliters
    }

    /// Tagesziel vom iPhone; es gilt auch an einem neuen Tag weiter.
    var goalMilliliters: Int? { state?.goalMilliliters }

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

    /// Nimmt die zuletzt gespeicherte Menge zurück. Liegt sie noch in der
    /// Warteschlange, geht sie nie raus; ist sie schon unterwegs oder gebucht,
    /// schickt die Uhr „Rückgängig" mit derselben ID, bis das iPhone antwortet.
    func undoLastSaved() {
        guard let id = lastSavedID else { return }
        queue.removeAll { $0.id == id }
        if !undoQueue.contains(where: { $0.id == id }) {
            undoQueue.append(PendingWaterUndo(undo: WatchWaterUndo(id: id), sentAt: nil))
        }
        lastSavedID = nil
        lastSavedConfirmed = false
        showsRejection = false
        persistQueue()
        persistUndo()
        WKInterfaceDevice.current().play(.click)
        flush()
    }

    /// Schickt alles, was noch nicht raus ist oder zu lange ohne Antwort.
    func flush() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let now = Date()
        undoQueue.removeAll { now.timeIntervalSince($0.createdAt) >= Self.undoLifetime }
        for index in undoQueue.indices {
            if let sentAt = undoQueue[index].sentAt, now.timeIntervalSince(sentAt) < Self.resendAfter { continue }
            guard let info = try? WatchWaterMessage.userInfo(for: undoQueue[index].undo) else { continue }
            WCSession.default.transferUserInfo(info)
            if WCSession.default.isReachable {
                WCSession.default.sendMessage(info, replyHandler: nil, errorHandler: nil)
            }
            undoQueue[index].sentAt = now
        }
        persistUndo()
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
        if reply.outcome == .undone {
            undoQueue.removeAll { $0.id == reply.id }
            persistUndo()
            return
        }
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
        publishWidgets()
    }

    /// Nur vom iPhone bestätigte Mengen, wie in der App.
    private func publishWidgets() {
        guard let state else { return }
        WatchWidgetPublisher.update {
            $0.water = .init(day: state.day, totalMilliliters: state.totalMilliliters, goalMilliliters: state.goalMilliliters)
        }
    }

    private func persistUndo() {
        if let data = try? JSONEncoder().encode(undoQueue) {
            UserDefaults.standard.set(data, forKey: Self.undoKey)
        }
    }

    private func persistQueue() {
        if let data = try? JSONEncoder().encode(queue) {
            UserDefaults.standard.set(data, forKey: Self.queueKey)
        }
    }
}
