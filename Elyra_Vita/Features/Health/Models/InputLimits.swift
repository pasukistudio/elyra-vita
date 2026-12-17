import Foundation

/// Gültige Bereiche und Auswertung von Hand eingegebener Mengen.
enum InputLimits {
    static let weightRange = 20.0 ... 400.0
    static let waterRange = 1 ... 5000

    /// Gewicht in kg; Komma oder Punkt, nur innerhalb des gültigen Bereichs.
    static func weight(from text: String) -> Double? {
        let normalized = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard let value = Double(normalized), weightRange.contains(value) else { return nil }
        return value
    }

    /// Wassermenge in ml. Mit Komma oder Punkt gilt die Eingabe als Liter
    /// ("1,5" sind 1500 ml), sonst als Millilitern.
    static func waterAmount(from text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let amount: Int
        if trimmed.contains(",") || trimmed.contains(".") {
            let normalized = trimmed.replacingOccurrences(of: ",", with: ".")
            guard let liters = Double(normalized) else { return nil }
            amount = Int((liters * 1000).rounded())
        } else {
            guard let value = Int(trimmed) else { return nil }
            amount = value
        }
        return waterRange.contains(amount) ? amount : nil
    }
}
