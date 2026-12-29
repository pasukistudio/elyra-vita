import Foundation

/// Rezepte, Rezeptbücher und Gewohnheiten, die der Abgleich hier liegen lässt, weil der
/// Server sie nicht annähme (`SyncState.keptLocal`). Nichts geht verloren;
/// die Meldung sagt, warum etwas nicht auf den anderen Geräten ankommt.
nonisolated enum SyncKeptLocal {
    enum Reason: String {
        /// Grenze je Bereich erreicht (5.000 Rezepte, 200 Bücher, 500 Gewohnheiten).
        case limit
        /// Verletzt eine Grenze der Datenbank (`RecipeSyncRules`, `HabitSyncRules`).
        case invalid
    }

    static func key(scope: String, table: SyncTable, reason: Reason) -> String {
        "\(scope)/\(table.rawValue)/\(reason.rawValue)"
    }

    /// Verständliche Meldung für die Einstellungen; nil, wenn alles abgeglichen ist.
    static func message(for counts: [String: Int]) -> String? {
        var totals: [String: Int] = [:]
        for (key, count) in counts where count > 0 {
            let parts = key.split(separator: "/")
            guard parts.count == 3 else { continue }
            totals["\(parts[1])/\(parts[2])", default: 0] += count
        }
        func total(_ table: SyncTable, _ reason: Reason) -> Int {
            totals["\(table.rawValue)/\(reason.rawValue)"] ?? 0
        }
        var sentences: [String] = []
        let recipesOverLimit = total(.recipes, .limit)
        if recipesOverLimit > 0 {
            sentences.append("Es lassen sich höchstens 5.000 Rezepte abgleichen. "
                + (recipesOverLimit == 1 ? "Ein weiteres bleibt" : "\(recipesOverLimit) weitere bleiben")
                + " nur auf diesem Gerät.")
        }
        let booksOverLimit = total(.recipeBooks, .limit)
        if booksOverLimit > 0 {
            sentences.append("Es lassen sich höchstens 200 Rezeptbücher abgleichen. "
                + (booksOverLimit == 1 ? "Ein weiteres bleibt" : "\(booksOverLimit) weitere bleiben")
                + " nur auf diesem Gerät.")
        }
        let invalidRecipes = total(.recipes, .invalid)
        if invalidRecipes > 0 {
            sentences.append((invalidRecipes == 1 ? "Ein Rezept passt" : "\(invalidRecipes) Rezepte passen")
                + " nicht in den Abgleich (zum Beispiel sehr lange Texte, mehr als 200 Zutaten oder eine "
                + "Adresse, die nicht mit http beginnt) und "
                + (invalidRecipes == 1 ? "bleibt" : "bleiben") + " nur auf diesem Gerät.")
        }
        let invalidBooks = total(.recipeBooks, .invalid)
        if invalidBooks > 0 {
            sentences.append((invalidBooks == 1 ? "Ein Rezeptbuch hat" : "\(invalidBooks) Rezeptbücher haben")
                + " einen Namen mit mehr als 200 Zeichen und "
                + (invalidBooks == 1 ? "bleibt" : "bleiben") + " nur auf diesem Gerät.")
        }
        let habitsOverLimit = total(.habits, .limit)
        if habitsOverLimit > 0 {
            sentences.append("Es lassen sich höchstens 500 Gewohnheiten abgleichen. "
                + (habitsOverLimit == 1 ? "Eine weitere bleibt" : "\(habitsOverLimit) weitere bleiben")
                + " nur auf diesem Gerät.")
        }
        let invalidHabits = total(.habits, .invalid)
        if invalidHabits > 0 {
            sentences.append((invalidHabits == 1 ? "Eine Gewohnheit passt" : "\(invalidHabits) Gewohnheiten passen")
                + " nicht in den Abgleich (zum Beispiel ein sehr langer Name oder ein Health-Ziel außerhalb des "
                + "erlaubten Bereichs) und "
                + (invalidHabits == 1 ? "bleibt" : "bleiben") + " nur auf diesem Gerät.")
        }
        let invalidCompletions = total(.habitCompletions, .invalid)
        if invalidCompletions > 0 {
            sentences.append((invalidCompletions == 1 ? "Ein Haken einer Gewohnheit liegt"
                    : "\(invalidCompletions) Haken von Gewohnheiten liegen")
                + " in der Zukunft oder vor dem Jahr 2000 und "
                + (invalidCompletions == 1 ? "bleibt" : "bleiben") + " nur auf diesem Gerät.")
        }
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }
}
