import Foundation

enum NutritionNumberParser {
    /// Liest deutsche und englische Schreibweise: „1,5“, „1.5“, „1.000“ und „1.000,5“.
    /// Ohne Komma gilt ein Punkt mit genau drei Ziffern danach („1.000“) als
    /// Tausendertrenner; „0.500“ bleibt eine halbe Einheit.
    nonisolated static func parse(_ text: String) -> Double? {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        if cleaned.contains(",") {
            cleaned = cleaned
                .replacingOccurrences(of: ".", with: "")
                .replacingOccurrences(of: ",", with: ".")
        } else if cleaned.range(of: #"^[1-9][0-9]{0,2}(\.[0-9]{3})+$"#, options: .regularExpression) != nil {
            cleaned = cleaned.replacingOccurrences(of: ".", with: "")
        }

        guard let value = Double(cleaned), value.isFinite else { return nil }
        return value
    }

    nonisolated static func format(_ value: Double) -> String {
        String(format: "%.2f", value)
            .replacingOccurrences(of: #"\.00$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(\.[0-9])0$"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: ".", with: ",")
    }
}
