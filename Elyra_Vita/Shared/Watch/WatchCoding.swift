import Foundation

/// Wie die Nachrichten zwischen iPhone und Uhr kodiert werden. Die Arten
/// unterscheiden sich nur im Datumsformat und sind zwischen alten und neuen
/// Versionen nicht austauschbar: Jeder Nachrichtentyp behält seine Art.
nonisolated enum WatchCoding: Sendable {
    /// Daten als ISO 8601: Gewicht, Wasser, Gewohnheiten.
    case iso8601
    /// Daten im Standard des `JSONEncoder` (Sekunden seit 2001): Listen und Aufgaben.
    case plain

    func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        if self == .iso8601 { encoder.dateEncodingStrategy = .iso8601 }
        return try encoder.encode(value)
    }

    /// Der Wert unter `key`, oder `nil`, wenn er fehlt oder nicht passt.
    func decode<T: Decodable>(_ type: T.Type, key: String, from dictionary: [String: Any]) -> T? {
        guard let data = dictionary[key] as? Data else { return nil }
        let decoder = JSONDecoder()
        if self == .iso8601 { decoder.dateDecodingStrategy = .iso8601 }
        return try? decoder.decode(type, from: data)
    }
}
