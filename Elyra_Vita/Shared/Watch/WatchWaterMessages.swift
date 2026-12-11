import Foundation

// MARK: - Wassereintrag der Uhr

/// Eine Wassermenge, die auf der Uhr eingegeben wurde. Die ID entsteht auf
/// der Uhr und wird zur ID des `WaterEntry`: kommt dieselbe Nachricht
/// zweimal an, entsteht kein zweiter Eintrag.
nonisolated struct WatchWaterRequest: Codable, Equatable, Identifiable, Sendable {
    /// Erlaubter Bereich und Schritt der Eingabe in Millilitern.
    static let allowedRange: ClosedRange<Int> = 50...1000
    static let step = 50
    /// Feinste zulässige Einheit (Schnellwahl wie 330 ml), die Crown rastet in `step`.
    static let validStep = 10
    /// Menge des Haupt-Tipps.
    static let defaultAmount = 250

    var id: UUID
    var milliliters: Int
    /// Zeitpunkt des Speicherns auf der Uhr.
    var createdAt: Date

    init(id: UUID = UUID(), milliliters: Int, createdAt: Date = Date()) {
        self.id = id
        self.milliliters = milliliters
        self.createdAt = createdAt
    }

    /// Im erlaubten Bereich und in 10er-Schritten.
    var isValid: Bool {
        Self.allowedRange.contains(milliliters) && milliliters % Self.validStep == 0
    }
}

/// Antwort des iPhones auf einen Wassereintrag.
nonisolated struct WatchWaterReply: Codable, Equatable, Identifiable, Sendable {
    enum Outcome: String, Codable, Sendable {
        /// Neu angelegt.
        case booked
        /// Die ID war schon da; nichts doppelt angelegt.
        case duplicate
        /// Menge oder Nachricht unzulässig.
        case rejected
    }

    var id: UUID
    var outcome: Outcome

    /// Das iPhone hat den Eintrag (jetzt oder früher) übernommen.
    var isAccepted: Bool { outcome != .rejected }
}

/// Tagessumme vom iPhone, die die Uhr anzeigt.
nonisolated struct WatchWaterState: Codable, Equatable, Sendable {
    /// Summe des Tages in Millilitern.
    var totalMilliliters: Int
    /// Tag, zu dem die Summe gehört (Beginn des Tages).
    var day: Date
    /// Favoriten vom iPhone für die Schnellwahl; fehlt bei älteren Ständen.
    var favorites: [Int]? = nil
}

// MARK: - Nachrichten

/// Wie iPhone und Uhr beim Wasser über WatchConnectivity sprechen.
nonisolated enum WatchWaterMessage {
    /// Schlüssel im User Info (Uhr zum iPhone).
    static let entryKey = "waterEntry"
    /// Schlüssel im User Info (iPhone zur Uhr).
    static let replyKey = "waterReply"
    /// Schlüssel im Application Context (iPhone zur Uhr).
    static let stateKey = "waterState"

    static func userInfo(for request: WatchWaterRequest) throws -> [String: Any] {
        [entryKey: try encoder.encode(request)]
    }

    static func userInfo(for reply: WatchWaterReply) throws -> [String: Any] {
        [replyKey: try encoder.encode(reply)]
    }

    static func context(for state: WatchWaterState) throws -> [String: Any] {
        [stateKey: try encoder.encode(state)]
    }

    static func request(from userInfo: [String: Any]) -> WatchWaterRequest? {
        decode(WatchWaterRequest.self, key: entryKey, from: userInfo)
    }

    static func reply(from userInfo: [String: Any]) -> WatchWaterReply? {
        decode(WatchWaterReply.self, key: replyKey, from: userInfo)
    }

    static func state(from context: [String: Any]) -> WatchWaterState? {
        decode(WatchWaterState.self, key: stateKey, from: context)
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
