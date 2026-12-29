import Foundation

/// Woraus eine Seite ihre Rezepte zeigt: alle, die Favoriten oder ein Buch.
enum RecipeCollection: Hashable {
    case all
    case favorites
    case book(UUID)
}

/// Filter aus dem Filter-Sheet. Unabhängig von SwiftUI, damit er testbar ist.
struct RecipeDetailFilter: Equatable {
    /// Gewünschte Zutaten, mit Komma getrennt („Nudeln, Erbsen“).
    var ingredientText = ""
    /// `true`: jede Zutat muss vorkommen; `false`: eine genügt.
    var matchAllIngredients = false
    /// Höchste Zubereitungszeit in Minuten; `nil` = beliebig.
    var maximumMinutes: Int?
    /// Nur Rezepte mit hinterlegten Kalorien bis zu diesem Wert je Portion.
    var maximumCalories: Int?

    /// Die einzelnen Zutatenbegriffe ohne Leerstellen.
    var ingredientTerms: [String] {
        ingredientText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Anzahl aktiver Filter für „Filter (2)“.
    var activeCount: Int {
        (ingredientTerms.isEmpty ? 0 : 1) + (maximumMinutes == nil ? 0 : 1) + (maximumCalories == nil ? 0 : 1)
    }

    var isActive: Bool { activeCount > 0 }

    mutating func reset() {
        self = RecipeDetailFilter()
    }
}

/// Filtert und sortiert Rezepte für die Liste: Suche, Buch/Favoriten, Filter-Sheet, Sortierung.
struct RecipeListFilter {
    /// Was der Filter von einem Rezept braucht.
    struct Item {
        let id: UUID
        let title: String
        let prepMinutes: Int
        let calories: Double
        let isFavorite: Bool
        let updatedAt: Date
        let ingredientNames: [String]
    }

    var searchText = ""
    var collection: RecipeCollection = .all
    var details = RecipeDetailFilter()
    var sort: RecipeSort = .recent

    /// Liefert die passenden IDs in der gewünschten Reihenfolge.
    /// - Parameter bookRecipeIDs: Rezepte im gewählten Buch (nur bei `.book` genutzt).
    func apply(to items: [Item], bookRecipeIDs: Set<UUID> = []) -> [UUID] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let terms = details.ingredientTerms
        let matching = items.filter { item in
            switch collection {
            case .all: break
            case .favorites: guard item.isFavorite else { return false }
            case .book: guard bookRecipeIDs.contains(item.id) else { return false }
            }
            if !query.isEmpty,
               !item.title.localizedCaseInsensitiveContains(query),
               !item.ingredientNames.contains(where: { $0.localizedCaseInsensitiveContains(query) }) {
                return false
            }
            // Rezepte ohne Zeitangabe gelten als „Zeit unbekannt“ und fallen beim Zeitfilter heraus.
            if let maximum = details.maximumMinutes, item.prepMinutes <= 0 || item.prepMinutes > maximum {
                return false
            }
            if let maximum = details.maximumCalories, item.calories <= 0 || item.calories > Double(maximum) {
                return false
            }
            guard !terms.isEmpty else { return true }
            let hits = terms.map { term in item.ingredientNames.contains { $0.localizedCaseInsensitiveContains(term) } }
            return details.matchAllIngredients ? hits.allSatisfy { $0 } : hits.contains(true)
        }
        return sorted(matching).map(\.id)
    }

    /// Dasselbe mit den Rezepten selbst.
    func recipes(
        from recipes: [Recipe], ingredients: [RecipeIngredient], bookRecipeIDs: Set<UUID> = []
    ) -> [Recipe] {
        let names = Dictionary(grouping: ingredients, by: \.recipeID).mapValues { $0.map(\.name) }
        let byID = Dictionary(recipes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let items = recipes.map { recipe in
            Item(
                id: recipe.id, title: recipe.title, prepMinutes: recipe.prepMinutes,
                calories: recipe.caloriesPerServing, isFavorite: recipe.isFavorite, updatedAt: recipe.updatedAt,
                ingredientNames: names[recipe.id] ?? []
            )
        }
        return apply(to: items, bookRecipeIDs: bookRecipeIDs).compactMap { byID[$0] }
    }

    private func sorted(_ items: [Item]) -> [Item] {
        switch sort {
        case .recent:
            return items.sorted { $0.updatedAt > $1.updatedAt }
        case .title:
            return items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .time:
            // Ohne Zeitangabe ans Ende, sonst stünden sie als „0 Min.“ vorne.
            return items.sorted { lhs, rhs in
                let left = lhs.prepMinutes > 0 ? lhs.prepMinutes : .max
                let right = rhs.prepMinutes > 0 ? rhs.prepMinutes : .max
                return left == right ? lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending : left < right
            }
        case .calories:
            return items.sorted { lhs, rhs in
                let left = lhs.calories > 0 ? lhs.calories : .greatestFiniteMagnitude
                let right = rhs.calories > 0 ? rhs.calories : .greatestFiniteMagnitude
                return left == right ? lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending : left < right
            }
        }
    }
}
