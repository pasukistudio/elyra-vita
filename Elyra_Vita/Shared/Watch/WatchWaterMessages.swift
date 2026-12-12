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
        /// Antwort auf „Rückgängig": der Eintrag ist weg oder war nie da.
        case undone
    }

    var id: UUID
    var outcome: Outcome

    /// Das iPhone hat den Eintrag (jetzt oder früher) übernommen.
    var isAccepted: Bool { outcome == .booked || outcome == .duplicate }
}

/// „Rückgängig" nach dem Buchen auf der Uhr. Dieselbe ID wie die Menge: das
/// iPhone entfernt den Eintrag mit dieser ID, und wenn die Menge erst danach
/// ankommt, bucht es sie nicht mehr. Mehrfach geschickt schadet nichts.
nonisolated struct WatchWaterUndo: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
}

/// Tagessumme vom iPhone, die die Uhr anzeigt.
nonisolated struct WatchWaterState: Codable, Equatable, Sendable {
    /// Summe des Tages in Millilitern.
    var totalMilliliters: Int
    /// Tag, zu dem die Summe gehört (Beginn des Tages).
    var day: Date
    /// Favoriten vom iPhone für die Schnellwahl; fehlt bei älteren Ständen.
    var favorites: [Int]? = nil
    /// Tagesziel aus dem Profil; fehlt bei älteren Ständen.
    var goalMilliliters: Int? = nil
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

    /// Schlüssel im User Info (Uhr zum iPhone) für „Rückgängig".
    static let undoKey = "waterUndo"

    static func userInfo(for undo: WatchWaterUndo) throws -> [String: Any] {
        [undoKey: try encoder.encode(undo)]
    }

    static func undo(from userInfo: [String: Any]) -> WatchWaterUndo? {
        decode(WatchWaterUndo.self, key: undoKey, from: userInfo)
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

// MARK: - Alter des Stands

/// Text „Stand: HH:mm" für die Uhr: wann sie zuletzt etwas vom iPhone bekam.
nonisolated enum WatchStand {
    static func text(
        _ date: Date?,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> String {
        guard let date else { return "Noch kein Stand vom iPhone" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        let sameDay = calendar.isDate(date, inSameDayAs: now)
        formatter.dateFormat = sameDay ? "HH:mm" : "dd.MM. HH:mm"
        return "Stand: \(formatter.string(from: date))"
    }
}
