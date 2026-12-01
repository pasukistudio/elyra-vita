import Foundation

struct RecipeIngredientValue {
    let amount: String
    let unit: String
    let name: String
}

struct RecipeNutritionTotals {
    var calories = 0.0
    var protein = 0.0
    var carbohydrates = 0.0
    var fat = 0.0
    var recognizedIngredients = 0
    var unrecognizedIngredients = 0
}

struct RecipeNutritionCalculator {
    func calculate(
        ingredients: [RecipeIngredientValue],
        foods: [NutritionFood],
        servings: Int
    ) -> RecipeNutritionTotals {
        var totals = RecipeNutritionTotals()
        for ingredient in ingredients {
            guard let food = bestMatch(for: ingredient.name, in: foods),
                  let amount = parseAmount(ingredient.amount), amount > 0,
                  let baseAmount = baseAmount(amount: amount, unit: ingredient.unit, food: food)
            else {
                if !ingredient.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    totals.unrecognizedIngredients += 1
                }
                continue
            }

            let factor = baseAmount / 100
            totals.calories += food.caloriesPer100 * factor
            totals.protein += food.proteinPer100 * factor
            totals.carbohydrates += food.carbohydratesPer100 * factor
            totals.fat += food.fatPer100 * factor
            totals.recognizedIngredients += 1
        }

        let divisor = Double(max(servings, 1))
        totals.calories /= divisor
        totals.protein /= divisor
        totals.carbohydrates /= divisor
        totals.fat /= divisor
        return totals
    }

    /// Vergleicht ganze Wörter, nie Wortteile: „Weizenmehl“ ist kein „Ei“.
    /// Lieber bleibt eine Zutat unerkannt, als dass sie falsch gerechnet wird.
    private func bestMatch(for name: String, in foods: [NutritionFood]) -> NutritionFood? {
        let ingredient = words(name)
        guard !ingredient.isEmpty else { return nil }

        // 1. Gleicher Name.
        if let exact = foods.first(where: { words($0.name) == ingredient }) {
            return exact
        }

        // 2. Das Lebensmittel steckt vollständig in der Angabe („frische Eier“).
        let contained = foods
            .map { food in (food, baseWords(food.name)) }
            .filter { _, base in
                !base.isEmpty && base.allSatisfy { part in
                    ingredient.contains { isSameWord($0, part) }
                }
            }
        if let match = contained.max(by: { $0.1.joined().count < $1.1.joined().count }) {
            return match.0
        }

        // 3. Die Angabe ist der Anfang des Lebensmittels („Reis“ → „Reis, gekocht“).
        return foods
            .filter { food in
                let candidate = words(food.name)
                return candidate.count >= ingredient.count
                    && zip(ingredient, candidate).allSatisfy { isSameWord($0, $1) }
            }
            .min { $0.name.count < $1.name.count }
    }

    /// Der Name ohne Zusätze nach dem Komma und ohne Zahlen („Milch 1,5 %“ → „milch“).
    private func baseWords(_ name: String) -> [String] {
        let withoutNumbers = name.replacingOccurrences(of: "[0-9]+([.,][0-9]+)?", with: " ", options: .regularExpression)
        let first = withoutNumbers.split(separator: ",").first.map(String.init) ?? withoutNumbers
        return words(first)
    }

    private func words(_ value: String) -> [String] {
        normalize(value).split(separator: " ").map(String.init)
    }

    /// Gleiches Wort, auch in einfacher Mehrzahl („Bananen“, „Kartoffeln“, „Eier“).
    private func isSameWord(_ word: String, _ base: String) -> Bool {
        if word == base {
            return true
        }
        if base.hasSuffix("e") || base.hasSuffix("el") {
            return word == base + "n"
        }
        return base == "ei" && word == "eier"
    }

    private func baseAmount(amount: Double, unit: String, food: NutritionFood) -> Double? {
        switch unit.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        case "g", "gramm", "gram": return amount
        case "kg": return amount * 1000
        case "ml": return amount
        case "l": return amount * 1000
        case "stück", "stueck", "piece":
            guard let pieceWeight = food.pieceWeight, pieceWeight > 0 else { return nil }
            return amount * pieceWeight
        default: return nil
        }
    }

    private func parseAmount(_ text: String) -> Double? {
        let cleaned = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        if let value = Double(cleaned) {
            return value
        }
        let parts = cleaned.split(separator: "/")
        guard parts.count == 2,
              let numerator = Double(parts[0].trimmingCharacters(in: .whitespaces)),
              let denominator = Double(parts[1].trimmingCharacters(in: .whitespaces)),
              denominator != 0 else { return nil }
        return numerator / denominator
    }

    private func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .replacingOccurrences(of: "[^a-z0-9äöüß ]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
