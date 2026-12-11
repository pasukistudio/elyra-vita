import Foundation
import Observation
import WatchConnectivity
import WatchKit

/// Eine Änderung, die das iPhone noch nicht bestätigt hat.
struct PendingHabit: Codable, Equatable, Identifiable {
    var request: WatchHabitRequest
    var sentAt: Date?

    var id: UUID { request.id }
}

/// Die heute fälligen Gewohnheiten und die noch nicht bestätigten Änderungen.
/// Die Sitzung zum iPhone gehört `WatchWeightStore`.
@Observable
final class WatchHabitStore {
    private static let queueKey = "watch.habitQueue"
    private static let stateKey = "watch.habitState"
    private static let resendAfter: TimeInterval = 300

    private(set) var queue: [PendingHabit] = []
    private(set) var state: WatchHabitState?

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.queueKey),
           let stored = try? JSONDecoder().decode([PendingHabit].self, from: data) {
            queue = stored
        }
        if let data = UserDefaults.standard.data(forKey: Self.stateKey),
           let stored = try? JSONDecoder().decode(WatchHabitState.self, from: data) {
            state = stored
        }
    }

    /// Heutige Liste mit den eigenen, noch offenen Änderungen darüber.
    /// Der Stand fehlt oder ist von einem früheren Tag: "nichts fällig" wäre dann falsch.
    var isStale: Bool {
        guard let state else { return true }
        return !Calendar.current.isDateInToday(state.day)
    }

    var items: [WatchHabitItem] {
        guard let state, Calendar.current.isDateInToday(state.day) else { return [] }
        return state.items.map { item in
            var shown = item
            if let pending = queue.last(where: { $0.request.habitID == item.id }) {
                shown.isDone = pending.request.isDone
            }
            return shown
        }
    }

    var doneCount: Int { items.filter(\.isDone).count }

    // MARK: - Abhaken

    func toggle(_ item: WatchHabitItem) {
        let request = WatchHabitRequest(habitID: item.id, day: .now, isDone: !item.isDone)
        queue.removeAll { $0.request.habitID == item.id }
        queue.append(PendingHabit(request: request, sentAt: nil))
        persistQueue()
        WKInterfaceDevice.current().play(.click)
        flush()
    }

    /// Schickt alles, was noch nicht raus ist oder zu lange ohne Bestätigung.
    func flush() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let now = Date()
        for index in queue.indices {
            if let sentAt = queue[index].sentAt, now.timeIntervalSince(sentAt) < Self.resendAfter { continue }
            guard let info = try? WatchHabitMessage.userInfo(for: queue[index].request) else { continue }
            WCSession.default.transferUserInfo(info)
            if WCSession.default.isReachable {
                WCSession.default.sendMessage(info, replyHandler: nil, errorHandler: nil)
            }
            queue[index].sentAt = now
        }
        persistQueue()
    }

    // MARK: - Stand vom iPhone

    /// Ein neuer Stand ersetzt den alten. Änderungen, die er schon zeigt, sind
    /// bestätigt; für Gewohnheiten, die es nicht mehr gibt, auch.
    func apply(state received: WatchHabitState) {
        state = received
        queue.removeAll { pending in
            guard let item = received.items.first(where: { $0.id == pending.request.habitID }) else { return true }
            return item.isDone == pending.request.isDone
        }
        if let data = try? JSONEncoder().encode(received) {
            UserDefaults.standard.set(data, forKey: Self.stateKey)
        }
        persistQueue()
    }

    private func persistQueue() {
        if let data = try? JSONEncoder().encode(queue) {
            UserDefaults.standard.set(data, forKey: Self.queueKey)
        }
    }
}
