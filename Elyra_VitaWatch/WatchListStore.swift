import Foundation
import Observation
import WatchConnectivity
import WatchKit

/// Eine Änderung, die das iPhone noch nicht bestätigt hat.
struct PendingListToggle: Codable, Equatable, Identifiable, WatchPending {
    var request: WatchListToggle
    var sentAt: Date?

    var id: UUID { request.id }
}

/// Einkaufs- und To-do-Listen vom iPhone und die noch offenen Änderungen.
/// Die Sitzung zum iPhone gehört `WatchWeightStore`.
@Observable
final class WatchListStore {
    private static let queueKey = "watch.listQueue"
    private static let stateKey = "watch.listState"

    private(set) var queue: [PendingListToggle] = []
    private(set) var state: WatchListState?

    init() {
        if let stored = WatchDefaults.load([PendingListToggle].self, key: Self.queueKey) {
            queue = stored
        }
        if let stored = WatchDefaults.load(WatchListState.self, key: Self.stateKey) {
            state = stored
        }
    }

    func groups(_ kind: WatchListKind) -> [WatchListGroup] {
        let stored = (kind == .shopping ? state?.shopping : state?.todos) ?? []
        return stored.map { group in
            var shown = group
            shown.items = group.items.map { item in
                var copy = item
                if let pending = queue.last(where: { $0.request.itemID == item.id }) {
                    copy.isDone = pending.request.isDone
                }
                return copy
            }
            // Offene zuerst, ohne die Reihenfolge innerhalb zu ändern.
            shown.items = shown.items.filter { !$0.isDone } + shown.items.filter(\.isDone)
            return shown
        }
    }

    func openCount(_ kind: WatchListKind) -> Int {
        groups(kind).reduce(0) { $0 + $1.items.filter { !$0.isDone }.count }
    }

    // MARK: - Abhaken

    func toggle(_ item: WatchListItem, kind: WatchListKind) {
        let request = WatchListToggle(kind: kind, itemID: item.id, isDone: !item.isDone)
        queue.removeAll { $0.request.itemID == item.id }
        queue.append(PendingListToggle(request: request, sentAt: nil))
        persistQueue()
        WKInterfaceDevice.current().play(.click)
        flush()
    }

    func flush() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let now = Date()
        WatchOutbox.send(&queue, now: now, userInfo: {
            try WatchListMessage.userInfo(for: $0.request)
        }, deliver: WCSession.default.deliver)
        persistQueue()
    }

    // MARK: - Stand vom iPhone

    /// Ein neuer Stand ersetzt den alten. Was er schon zeigt, ist bestätigt;
    /// Einträge, die es nicht mehr gibt, auch.
    func apply(state received: WatchListState) {
        state = received
        let all = (received.shopping + received.todos).flatMap(\.items)
        queue.removeAll { pending in
            guard let item = all.first(where: { $0.id == pending.request.itemID }) else { return true }
            return item.isDone == pending.request.isDone
        }
        WatchDefaults.save(received, key: Self.stateKey)
        persistQueue()
    }

    private func persistQueue() {
        WatchDefaults.save(queue, key: Self.queueKey)
    }
}
