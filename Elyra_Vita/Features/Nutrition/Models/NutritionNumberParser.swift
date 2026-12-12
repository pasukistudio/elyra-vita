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

    /// Liest Mengen aus Rezepten: „1,5“, „1/2“, „1 1/2“, „1½“ und „2-3“ (dann 2).
    nonisolated static func parseQuantity(_ text: String) -> Double? {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "–", with: "-")
        for (symbol, fraction) in ["½": " 1/2", "¼": " 1/4", "¾": " 3/4", "⅓": " 1/3", "⅔": " 2/3"] {
            cleaned = cleaned.replacingOccurrences(of: symbol, with: fraction)
        }
        if let dash = cleaned.firstIndex(of: "-"), dash != cleaned.startIndex {
            cleaned = String(cleaned[..<dash]).trimmingCharacters(in: .whitespaces)
        }

        var total = 0.0
        var found = false
        for part in cleaned.split(separator: " ") {
            if part.contains("/") {
                let pieces = part.split(separator: "/")
                guard pieces.count == 2,
                      let numerator = parse(String(pieces[0])),
                      let denominator = parse(String(pieces[1])),
                      denominator != 0 else { return nil }
                total += numerator / denominator
            } else if let value = parse(String(part)) {
                total += value
            } else {
                return nil
            }
            found = true
        }
        return found ? total : nil
    }

    nonisolated static func format(_ value: Double) -> String {
        String(format: "%.2f", value)
            .replacingOccurrences(of: #"\.00$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(\.[0-9])0$"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: ".", with: ",")
    }
}
