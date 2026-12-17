import Foundation
import Observation
import WatchConnectivity
import WatchKit

/// Eine Wassermenge, die das iPhone noch nicht bestätigt hat.
struct PendingWater: Codable, Equatable, Identifiable, WatchPending {
    var request: WatchWaterRequest
    /// Wann sie zuletzt an das iPhone gegeben wurde.
    var sentAt: Date?

    var id: UUID { request.id }
}

/// Ein „Rückgängig", das das iPhone noch nicht bestätigt hat.
struct PendingWaterUndo: Codable, Equatable, Identifiable, WatchPending {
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

    private(set) var queue: [PendingWater] = []
    private(set) var undoQueue: [PendingWaterUndo] = []
    private(set) var state: WatchWaterState?
    private(set) var lastSavedID: UUID?
    private(set) var lastSavedConfirmed = false
    var showsRejection = false

    init() {
        if let stored = WatchDefaults.load([PendingWater].self, key: Self.queueKey) {
            queue = stored
        }
        if let stored = WatchDefaults.load([PendingWaterUndo].self, key: Self.undoKey) {
            undoQueue = stored.filter { Date().timeIntervalSince($0.createdAt) < Self.undoLifetime }
        }
        if let stored = WatchDefaults.load(WatchWaterState.self, key: Self.stateKey) {
            state = stored
        }
        publishWidgets()
    }

    /// Summe von heute: der Stand des iPhones und die Mengen, die noch auf seine
    /// Bestätigung warten (zum Beispiel ohne Verbindung). Ein alter Stand zählt nicht.
    var todayMilliliters: Int {
        let calendar = Calendar.current
        let confirmed = state.map { calendar.isDateInToday($0.day) ? $0.totalMilliliters : 0 } ?? 0
        let waiting = queue
            .filter { calendar.isDateInToday($0.request.createdAt) }
            .reduce(0) { $0 + $1.request.milliliters }
        return confirmed + waiting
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
    /// `resendingAll`: Das iPhone ist gerade wieder erreichbar, alles Offene geht sofort raus.
    func flush(resendingAll: Bool = false) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let now = Date()
        let reachable = WCSession.default.isReachable
        undoQueue.removeAll { now.timeIntervalSince($0.createdAt) >= Self.undoLifetime }
        WatchOutbox.send(&undoQueue, now: now, reachable: reachable, isDue: resendingAll ? { _ in true } : nil, userInfo: {
            try WatchWaterMessage.userInfo(for: $0.undo)
        }, deliver: WCSession.default.deliver)
        persistUndo()
        WatchOutbox.send(&queue, now: now, reachable: reachable, isDue: resendingAll ? { _ in true } : nil, userInfo: {
            try WatchWaterMessage.userInfo(for: $0.request)
        }, deliver: WCSession.default.deliver)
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
        WatchDefaults.save(received, key: Self.stateKey)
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
        WatchDefaults.save(undoQueue, key: Self.undoKey)
    }

    private func persistQueue() {
        WatchDefaults.save(queue, key: Self.queueKey)
    }
}
