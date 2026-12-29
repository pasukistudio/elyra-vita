import Foundation

/// Rechnet Zutatenmengen auf eine andere Portionenzahl um (nur Anzeige, gespeichert wird nichts).
enum RecipeAmountScaler {
    /// „200“ → „400“, „1,5“ → „3“, „1/2“ → „1“. Mengen, die keine reine Zahl sind
    /// („2-3“, „etwas“, „1 Prise“), bleiben unverändert.
    static func scale(_ amount: String, from baseServings: Int, to servings: Int) -> String {
        let trimmed = amount.trimmingCharacters(in: .whitespacesAndNewlines)
        guard baseServings > 0, servings > 0, servings != baseServings,
              let value = number(in: trimmed) else { return amount }
        let scaled = value * Double(servings) / Double(baseServings)
        return VitaFormat.decimal(scaled, upTo: scaled < 10 ? 2 : 0)
    }

    /// Menge und Einheit einer Zutat für die gewählten Portionen: „400 g“.
    static func quantityText(_ ingredient: RecipeIngredient, from baseServings: Int, to servings: Int) -> String {
        [scale(ingredient.amount, from: baseServings, to: servings), ingredient.unit]
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Menge für die Einkaufsliste, auf die gewählte Portionenzahl umgerechnet.
    /// Was keine reine Zahl ist, wird wie bisher gelesen und nicht skaliert.
    static func quantity(_ amount: String, from baseServings: Int, to servings: Int) -> Double {
        let trimmed = amount.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = NutritionNumberParser.parseQuantity(amount)
        guard baseServings > 0, servings > 0, servings != baseServings,
              let number = number(in: trimmed) else { return parsed ?? 1 }
        return (parsed ?? number) * Double(servings) / Double(baseServings)
    }

    /// Liest „200“, „1.000“, „1,5“, „1.5“, „1/2“, „1 1/2“ und „½“; alles andere ergibt `nil`.
    static func number(in text: String) -> Double? {
        var cleaned = text
        for (symbol, fraction) in ["½": " 1/2", "¼": " 1/4", "¾": " 3/4", "⅓": " 1/3", "⅔": " 2/3"] {
            cleaned = cleaned.replacingOccurrences(of: symbol, with: fraction)
        }
        let parts = cleaned.split(separator: " ")
        guard !parts.isEmpty, parts.count <= 2 else { return nil }
        var total = 0.0
        for part in parts {
            // Nur Ziffern, Komma, Punkt und Bruchstrich: „inf“ oder „1e3“ sind keine Mengen.
            guard part.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "," || $0 == "." || $0 == "/") }) else { return nil }
            if let slash = part.firstIndex(of: "/") {
                guard let top = Double(part[..<slash]),
                      let bottom = Double(part[part.index(after: slash)...]), bottom > 0 else { return nil }
                total += top / bottom
            } else {
                // Wie überall in der App: „1.000“ ist tausend, „1,5“ und „1.5“ eineinhalb.
                guard let value = NutritionNumberParser.parse(String(part)) else { return nil }
                total += value
            }
        }
        return total > 0 && total.isFinite ? total : nil
    }
}
