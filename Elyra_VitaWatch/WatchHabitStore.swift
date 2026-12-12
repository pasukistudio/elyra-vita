import Foundation
import Observation
import WatchConnectivity
import WatchKit

/// Die heute fälligen Gewohnheiten und die noch nicht bestätigten Änderungen.
/// Die Sitzung zum iPhone gehört `WatchWeightStore`.
@Observable
final class WatchHabitStore {
    private static let queueKey = "watch.habitQueue"
    private static let stateKey = "watch.habitState"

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
        publishWidgets()
    }

    /// Der Stand fehlt oder ist von einem früheren Tag: "nichts fällig" wäre dann falsch.
    var isStale: Bool {
        guard let state else { return true }
        return !Calendar.current.isDateInToday(state.day)
    }

    /// Heutige Liste mit den eigenen, noch offenen Änderungen darüber.
    var items: [WatchHabitItem] {
        guard let state, Calendar.current.isDateInToday(state.day) else { return [] }
        return WatchHabitQueue.merged(state, with: queue)
    }

    var doneCount: Int { items.filter(\.isDone).count }

    // MARK: - Abhaken

    func toggle(_ item: WatchHabitItem) {
        let request = WatchHabitRequest(habitID: item.id, day: .now, isDone: !item.isDone)
        queue = WatchHabitQueue.adding(request, to: queue)
        persistQueue()
        publishWidgets()
        WKInterfaceDevice.current().play(.click)
        flush()
    }

    /// Schickt alles, was noch nicht raus ist oder zu lange ohne Bestätigung.
    func flush() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let now = Date()
        let outstanding = WCSession.default.outstandingUserInfoTransfers
            .compactMap { WatchHabitMessage.request(from: $0.userInfo)?.id }
        queue = WatchHabitQueue.removingDelivered(from: queue, outstanding: Set(outstanding), now: now)
        for index in queue.indices {
            guard WatchHabitQueue.isDue(queue[index], now: now) else { continue }
            guard let info = try? WatchHabitMessage.userInfo(for: queue[index].request) else { continue }
            WCSession.default.transferUserInfo(info)
            if WCSession.default.isReachable {
                WCSession.default.sendMessage(info, replyHandler: nil, errorHandler: nil)
            }
            queue[index].sentAt = now
        }
        persistQueue()
    }

    /// Das System konnte die Änderung nicht zustellen.
    func transferFailed(_ request: WatchHabitRequest) {
        queue = WatchHabitQueue.requeueing(request, in: queue)
        persistQueue()
    }

    // MARK: - Stand vom iPhone

    /// Ein neuer Stand ersetzt den alten. Änderungen seines Tages, die er schon
    /// zeigt, sind bestätigt; für Gewohnheiten, die es nicht mehr gibt, auch.
    func apply(state received: WatchHabitState) {
        state = received
        queue = WatchHabitQueue.removingConfirmed(by: received, from: queue)
        if let data = try? JSONEncoder().encode(received) {
            UserDefaults.standard.set(data, forKey: Self.stateKey)
        }
        persistQueue()
        publishWidgets()
    }

    private func publishWidgets() {
        guard let state else { return }
        WatchWidgetPublisher.update {
            let shown = WatchHabitQueue.merged(state, with: queue)
            $0.habits = .init(day: state.day, items: shown.map { .init(name: $0.name, isDone: $0.isDone) })
        }
    }

    private func persistQueue() {
        if let data = try? JSONEncoder().encode(queue) {
            UserDefaults.standard.set(data, forKey: Self.queueKey)
        }
    }
}
