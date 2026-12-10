import Foundation

// MARK: - Einkauf und Aufgaben auf der Uhr

/// Ein Artikel oder eine Aufgabe, so wie die Uhr sie zeigt.
nonisolated struct WatchListItem: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var title: String
    /// Menge oder Fälligkeit, wenn es etwas zu sagen gibt.
    var detail: String?
    var isDone: Bool
}

/// Eine Liste mit ihren Einträgen. Offene stehen vorn, erledigte danach.
nonisolated struct WatchListGroup: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var items: [WatchListItem]
}

/// Einkaufslisten und To-do-Listen vom iPhone.
nonisolated struct WatchListState: Codable, Equatable, Sendable {
    var shopping: [WatchListGroup]
    var todos: [WatchListGroup]
}

nonisolated enum WatchListKind: String, Codable, Sendable {
    case shopping
    case todo
}

/// Abhaken oder Zurücknehmen. Ein Zustand und kein Zähler: doppelte
/// Zustellung ändert nichts.
nonisolated struct WatchListToggle: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var kind: WatchListKind
    var itemID: UUID
    var isDone: Bool

    init(id: UUID = UUID(), kind: WatchListKind, itemID: UUID, isDone: Bool) {
        self.id = id
        self.kind = kind
        self.itemID = itemID
        self.isDone = isDone
    }
}

nonisolated enum WatchListMessage {
    /// Schlüssel im User Info (Uhr zum iPhone).
    static let requestKey = "listToggle"
    /// Schlüssel im Application Context (iPhone zur Uhr).
    static let stateKey = "listState"

    static func userInfo(for request: WatchListToggle) throws -> [String: Any] {
        [requestKey: try encoder.encode(request)]
    }

    static func context(for state: WatchListState) throws -> [String: Any] {
        [stateKey: try encoder.encode(state)]
    }

    static func request(from userInfo: [String: Any]) -> WatchListToggle? {
        decode(WatchListToggle.self, key: requestKey, from: userInfo)
    }

    static func state(from context: [String: Any]) -> WatchListState? {
        decode(WatchListState.self, key: stateKey, from: context)
    }

    private static func decode<T: Decodable>(_ type: T.Type, key: String, from dictionary: [String: Any]) -> T? {
        guard let data = dictionary[key] as? Data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static var encoder: JSONEncoder { JSONEncoder() }
}
