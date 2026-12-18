import Foundation

/// Ein Spaltenwert auf dem Weg zum und vom Server.
///
/// `array` und `object` sind JSON-Spalten (`jsonb`), etwa die Zutaten eines
/// Rezepts. Der Fingerabdruck schreibt Schlüssel auch darin sortiert
/// (`SyncFingerprint`); dieselben Werte ergeben so immer denselben Abdruck.
nonisolated indirect enum SyncValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case number(Decimal)
    case string(String)
    case array([SyncValue])
    case object([String: SyncValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Decimal.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([SyncValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: SyncValue].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(value): try container.encode(value)
        case let .int(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .string(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        }
    }

    var stringValue: String? {
        if case let .string(value) = self { return value }
        return nil
    }

    /// Ganze Zahl, auch wenn der Server sie als Kommazahl schickt (`1.0`).
    var intValue: Int? {
        switch self {
        case let .int(value): value
        case let .number(value): NSDecimalNumber(decimal: value).intValue
        default: nil
        }
    }

    var objectValue: [String: SyncValue]? {
        if case let .object(value) = self { return value }
        return nil
    }
}

typealias SyncRow = [String: SyncValue]

nonisolated extension [String: SyncValue] {
    func string(_ key: String) -> String? {
        if case let .string(value) = self[key] { return value }
        return nil
    }

    func uuid(_ key: String) -> UUID? {
        string(key).flatMap(UUID.init(uuidString:))
    }

    func bool(_ key: String) -> Bool? {
        if case let .bool(value) = self[key] { return value }
        return nil
    }

    func int(_ key: String) -> Int? {
        self[key]?.intValue
    }

    /// Eine JSON-Liste; nil, wenn die Spalte fehlt oder keine Liste ist.
    func array(_ key: String) -> [SyncValue]? {
        if case let .array(value) = self[key] { return value }
        return nil
    }

    func double(_ key: String) -> Double? {
        switch self[key] {
        // Über den Text, damit 0,333 nicht als 0,33299… ankommt.
        case let .number(value): Double(NSDecimalNumber(decimal: value).stringValue)
        case let .int(value): Double(value)
        case let .string(value): Double(value)
        default: nil
        }
    }

    var isDeleted: Bool {
        string("deleted_at") != nil
    }
}

/// Umwandlung zwischen Modellwerten und Spaltenwerten.
nonisolated enum SyncFormat {
    static func value(_ string: String) -> SyncValue {
        .string(string)
    }

    static func value(_ bool: Bool) -> SyncValue {
        .bool(bool)
    }

    static func value(_ int: Int) -> SyncValue {
        .int(int)
    }

    /// Der Server speichert Mengen mit drei Nachkommastellen.
    static func value(_ double: Double) -> SyncValue {
        .number(Decimal(string: String(format: "%.3f", double), locale: Locale(identifier: "en_US")) ?? 0)
    }

    static func value(_ uuid: UUID) -> SyncValue {
        .string(key(uuid))
    }

    static func value(_ date: Date?) -> SyncValue {
        date.map(timestamp) ?? .null
    }

    /// Postgres liefert UUIDs kleingeschrieben.
    static func key(_ uuid: UUID) -> String {
        uuid.uuidString.lowercased()
    }

    /// Aus ganzen Millisekunden zusammengesetzt: Kommazahlen würden beim
    /// Hin- und Zurückrechnen manchmal eine Millisekunde verlieren, und die
    /// Zeile sähe dann geändert aus.
    static func timestamp(_ date: Date) -> SyncValue {
        let milliseconds = Int((date.timeIntervalSince1970 * 1000).rounded())
        let seconds = Int((Double(milliseconds) / 1000).rounded(.down))
        let remainder = milliseconds - seconds * 1000
        let base = Date(timeIntervalSince1970: TimeInterval(seconds)).formatted(Date.ISO8601FormatStyle())
        return .string(base.replacingOccurrences(of: "Z", with: String(format: ".%03dZ", remainder)))
    }

    static func date(fromTimestamp text: String?) -> Date? {
        guard let text else { return nil }
        // Postgres sendet Mikrosekunden und "+00:00"; beide Formate genügen.
        return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text))
            ?? (try? Date.ISO8601FormatStyle().parse(text))
    }
}
