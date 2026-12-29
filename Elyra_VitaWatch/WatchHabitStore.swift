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
        if let stored = WatchDefaults.load([PendingHabit].self, key: Self.queueKey) {
            queue = stored
        }
        if let stored = WatchDefaults.load(WatchHabitState.self, key: Self.stateKey) {
            state = stored
        }
        #if DEBUG
        if WatchChoreDemo.isRequested {
            state = WatchChoreDemo.isNotLoaded ? nil : WatchChoreDemo.habitState()
        }
        #endif
        publishWidgets()
    }

    /// Die Liste für heute: der Stand vom iPhone oder, nach Mitternacht, sein
    /// mitgeschickter Plan für den neuen Tag.
    private var currentState: WatchHabitState? {
        state?.resolved(on: .now)
    }

    /// Kein Stand für heute: "nichts fällig" wäre dann falsch.
    var isStale: Bool {
        currentState == nil
    }

    /// Heutige Liste mit den eigenen, noch offenen Änderungen darüber.
    var items: [WatchHabitItem] {
        guard let currentState else { return [] }
        return WatchHabitQueue.merged(currentState, with: queue)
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
    /// `resendingAll`: Das iPhone ist gerade wieder erreichbar, alles Offene geht sofort raus.
    func flush(resendingAll: Bool = false) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let now = Date()
        let outstanding = WCSession.default.outstandingUserInfoTransfers
            .compactMap { WatchHabitMessage.request(from: $0.userInfo)?.id }
        queue = WatchHabitQueue.removingDelivered(from: queue, outstanding: Set(outstanding), now: now)
        WatchOutbox.send(&queue, now: now, isDue: { resendingAll || WatchHabitQueue.isDue($0, now: now) }, userInfo: {
            try WatchHabitMessage.userInfo(for: $0.request)
        }, deliver: WCSession.default.deliver)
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
        WatchDefaults.save(received, key: Self.stateKey)
        persistQueue()
        publishWidgets()
    }

    /// Heute mit eigenen Änderungen, dazu der Plan des Folgetags, solange er
    /// noch nicht selbst heute ist.
    private func publishWidgets() {
        guard let state else { return }
        let base = state.resolved(on: .now) ?? state
        let next = base.day == state.day ? state.nextState : nil
        WatchWidgetPublisher.update {
            $0.habits = .init(
                day: base.day,
                items: Self.widgetItems(WatchHabitQueue.merged(base, with: queue)),
                hasTimes: true,
                nextDay: next?.day,
                nextItems: next.map { Self.widgetItems(WatchHabitQueue.merged($0, with: queue)) }
            )
        }
    }

    private static func widgetItems(_ items: [WatchHabitItem]) -> [WatchWidgetSnapshot.Habit] {
        items.map { .init(name: $0.name, isDone: $0.isDone, minutes: $0.clockMinutes) }
    }

    private func persistQueue() {
        WatchDefaults.save(queue, key: Self.queueKey)
    }
}
