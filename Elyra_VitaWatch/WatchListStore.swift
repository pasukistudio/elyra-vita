import Foundation
import Observation
import WatchConnectivity
import WatchKit

/// Eine Änderung, die das iPhone noch nicht bestätigt hat.
struct PendingListToggle: Codable, Equatable, Identifiable {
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
    private static let resendAfter: TimeInterval = 300

    private(set) var queue: [PendingListToggle] = []
    private(set) var state: WatchListState?

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.queueKey),
           let stored = try? JSONDecoder().decode([PendingListToggle].self, from: data) {
            queue = stored
        }
        if let data = UserDefaults.standard.data(forKey: Self.stateKey),
           let stored = try? JSONDecoder().decode(WatchListState.self, from: data) {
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
        for index in queue.indices {
            if let sentAt = queue[index].sentAt, now.timeIntervalSince(sentAt) < Self.resendAfter { continue }
            guard let info = try? WatchListMessage.userInfo(for: queue[index].request) else { continue }
            WCSession.default.transferUserInfo(info)
            if WCSession.default.isReachable {
                WCSession.default.sendMessage(info, replyHandler: nil, errorHandler: nil)
            }
            queue[index].sentAt = now
        }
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
