import Foundation

// MARK: - Gewichtseintrag der Uhr

/// Ein Gewicht, das auf der Uhr eingegeben wurde. Die ID entsteht auf der
/// Uhr und wird zur ID des `WeightEntry`: kommt dieselbe Nachricht zweimal
/// an, entsteht kein zweiter Eintrag.
nonisolated struct WatchWeightRequest: Codable, Equatable, Identifiable, Sendable {
    /// Erlaubter Bereich und Schritt der Eingabe.
    static let allowedRange: ClosedRange<Double> = 30...250
    static let step: Double = 0.1

    var id: UUID
    var kilograms: Double
    /// Zeitpunkt des Speicherns auf der Uhr.
    var createdAt: Date

    init(id: UUID = UUID(), kilograms: Double, createdAt: Date = Date()) {
        self.id = id
        self.kilograms = kilograms
        self.createdAt = createdAt
    }

    /// Im erlaubten Bereich und auf 0,1 kg genau.
    var isValid: Bool {
        guard kilograms.isFinite, Self.allowedRange.contains(kilograms) else { return false }
        return abs(kilograms - Self.rounded(kilograms)) < 0.0001
    }

    /// Auf eine Nachkommastelle gerundet.
    static func rounded(_ kilograms: Double) -> Double {
        (kilograms * 10).rounded() / 10
    }
}

/// Antwort des iPhones auf einen Eintrag.
nonisolated struct WatchWeightReply: Codable, Equatable, Identifiable, Sendable {
    enum Outcome: String, Codable, Sendable {
        /// Neu angelegt.
        case booked
        /// Die ID war schon da; nichts doppelt angelegt.
        case duplicate
        /// Wert oder Nachricht unzulässig.
        case rejected
    }

    var id: UUID
    var outcome: Outcome

    /// Das iPhone hat den Eintrag (jetzt oder früher) übernommen.
    var isAccepted: Bool { outcome != .rejected }
}

/// Letzter Stand vom iPhone, den die Uhr zeigt und als Startwert nimmt.
nonisolated struct WatchWeightState: Codable, Equatable, Sendable {
    var kilograms: Double?
    var date: Date?
}

// MARK: - Nachrichten

/// Wie iPhone und Uhr über WatchConnectivity sprechen. Nur Foundation,
/// damit beide Seiten dieselbe Datei nutzen.
nonisolated enum WatchWeightMessage {
    /// Schlüssel im User Info (Uhr zum iPhone).
    static let entryKey = "weightEntry"
    /// Schlüssel im User Info (iPhone zur Uhr).
    static let replyKey = "weightReply"
    /// Schlüssel im Application Context (iPhone zur Uhr).
    static let stateKey = "weightState"

    static func userInfo(for request: WatchWeightRequest) throws -> [String: Any] {
        [entryKey: try coding.encode(request)]
    }

    static func userInfo(for reply: WatchWeightReply) throws -> [String: Any] {
        [replyKey: try coding.encode(reply)]
    }

    static func context(for state: WatchWeightState) throws -> [String: Any] {
        [stateKey: try coding.encode(state)]
    }

    static func request(from userInfo: [String: Any]) -> WatchWeightRequest? {
        coding.decode(WatchWeightRequest.self, key: entryKey, from: userInfo)
    }

    static func reply(from userInfo: [String: Any]) -> WatchWeightReply? {
        coding.decode(WatchWeightReply.self, key: replyKey, from: userInfo)
    }

    static func state(from context: [String: Any]) -> WatchWeightState? {
        coding.decode(WatchWeightState.self, key: stateKey, from: context)
    }

    /// Datumsformat dieser Nachrichten; nicht ändern (siehe `WatchCoding`).
    private static let coding = WatchCoding.iso8601
}
