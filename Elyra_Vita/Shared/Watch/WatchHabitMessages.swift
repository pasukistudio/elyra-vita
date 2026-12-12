import Foundation

// MARK: - Gewohnheiten auf der Uhr

/// Eine Gewohnheit, die heute fällig ist, so wie die Uhr sie zeigt.
nonisolated struct WatchHabitItem: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var isDone: Bool
    /// Uhrzeit der Erinnerung (z. B. "08:00"); fehlt ohne Erinnerung und bei älteren Ständen.
    var time: String? = nil
    /// SF-Symbol wie auf dem iPhone; fehlt bei älteren Ständen.
    var symbolName: String? = nil
    /// Rohwert aus `HabitColor`; fehlt ohne eigene Farbe (dann Grün) und bei älteren Ständen.
    var colorName: String? = nil
}

/// Die heute fälligen Gewohnheiten vom iPhone.
nonisolated struct WatchHabitState: Codable, Equatable, Sendable {
    /// Tag, zu dem die Liste gehört (Beginn des Tages).
    var day: Date
    var items: [WatchHabitItem]
}

/// Abhaken oder Zurücknehmen auf der Uhr. Das Ergebnis ist ein Zustand und
/// kein Zähler: dieselbe Nachricht zweimal zu verarbeiten ändert nichts.
nonisolated struct WatchHabitRequest: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var habitID: UUID
    var day: Date
    var isDone: Bool

    init(id: UUID = UUID(), habitID: UUID, day: Date, isDone: Bool) {
        self.id = id
        self.habitID = habitID
        self.day = day
        self.isDone = isDone
    }
}

nonisolated enum WatchHabitMessage {
    /// Schlüssel im User Info (Uhr zum iPhone).
    static let requestKey = "habitToggle"
    /// Schlüssel im Application Context (iPhone zur Uhr).
    static let stateKey = "habitState"

    static func userInfo(for request: WatchHabitRequest) throws -> [String: Any] {
        [requestKey: try encoder.encode(request)]
    }

    static func context(for state: WatchHabitState) throws -> [String: Any] {
        [stateKey: try encoder.encode(state)]
    }

    static func request(from userInfo: [String: Any]) -> WatchHabitRequest? {
        decode(WatchHabitRequest.self, key: requestKey, from: userInfo)
    }

    static func state(from context: [String: Any]) -> WatchHabitState? {
        decode(WatchHabitState.self, key: stateKey, from: context)
    }

    private static func decode<T: Decodable>(_ type: T.Type, key: String, from dictionary: [String: Any]) -> T? {
        guard let data = dictionary[key] as? Data else { return nil }
        return try? decoder.decode(type, from: data)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
