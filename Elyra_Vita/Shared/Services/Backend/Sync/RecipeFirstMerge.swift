import Foundation
import SwiftData

/// Erster Abgleich der Rezepte ohne Duplikate (#26).
///
/// Bis zum Abgleich lagen Rezepte nur auf dem jeweiligen Gerät; dasselbe
/// Rezept hat auf zwei Geräten deshalb zwei IDs. Einmal je Konto und Gerät,
/// nachdem die persönlichen Rezepte vom Server geladen sind und bevor lokale
/// zum ersten Mal hochgehen:
///
/// - Ein lokales Rezept, das der Server nicht kennt (kein Fingerabdruck) und
///   einem Server-Rezept gleicht, wird durch dieses ersetzt. **Gleich** heißt:
///   gleicher Titel ohne Groß/Klein und Leerzeichen und dieselben Zutaten
///   (Name, Menge, Einheit, ebenso verglichen, Reihenfolge egal). Jedes
///   Server-Rezept nimmt höchstens ein lokales auf: Wer ein Rezept bewusst
///   doppelt hat, behält es doppelt.
/// - Buchzuordnungen gehen auf die neue Rezept-ID (und damit auf eine neue
///   feste Eintrags-ID), ebenso der Verweis aus „Gekocht“ in der Ernährung.
///   Der Favorit bleibt, wenn er hier oder dort gesetzt war.
/// - Lokale Bücher mit dem Namen eines Server-Buchs gehen in diesem auf.
/// - Ähnliche, aber nicht gleiche Rezepte bleiben beide: lieber einmal doppelt
///   als etwas verlieren.
///
/// Wiederholbar: Bricht es ab, findet der nächste Lauf dieselben Paare, oder
/// keine mehr, weil die ersetzten Rezepte schon weg sind.
@MainActor
enum RecipeFirstMerge {
    struct Result: Equatable {
        /// Lokale Rezepte, die durch ein Server-Rezept ersetzt wurden.
        var recipes = 0
        /// Lokale Bücher, die in einem Server-Buch aufgegangen sind.
        var books = 0

        var isEmpty: Bool { recipes == 0 && books == 0 }
    }

    /// Vergleicht die lokalen Rezepte und Bücher mit denen des Bereichs
    /// `household` (nil: persönlich), die schon vom Server geladen sind, und
    /// speichert.
    @discardableResult
    static func merge(state: SyncState, household: String? = nil, in context: ModelContext) throws -> Result {
        func fromServer(_ table: SyncTable, _ id: UUID) -> Bool {
            let key = SyncState.key(table, SyncFormat.key(id))
            return state.fingerprints[key] != nil && state.householdOf[key] == household
        }
        func onlyHere(_ table: SyncTable, _ id: UUID) -> Bool {
            let key = SyncState.key(table, SyncFormat.key(id))
            return state.fingerprints[key] == nil && !state.ignored.contains(key)
        }
        // Feste Reihenfolge, damit zwei Läufe dieselben Paare bilden.
        func ordered<Model>(_ models: [Model], created: (Model) -> Date, id: (Model) -> UUID) -> [Model] {
            models.sorted { (created($0), SyncFormat.key(id($0))) < (created($1), SyncFormat.key(id($1))) }
        }

        // Bücher: gleicher Name heißt dasselbe Buch.
        let books = try context.fetch(FetchDescriptor<RecipeBook>())
        var serverBooks: [String: UUID] = [:]
        for book in ordered(books.filter { fromServer(.recipeBooks, $0.id) }, created: \.createdAt, id: \.id) {
            let name = normalized(book.name)
            if !name.isEmpty, serverBooks[name] == nil { serverBooks[name] = book.id }
        }
        var bookMap: [UUID: UUID] = [:]
        for book in books where onlyHere(.recipeBooks, book.id) {
            if let target = serverBooks[normalized(book.name)] { bookMap[book.id] = target }
        }

        // Rezepte: gleicher Titel und dieselben Zutaten, je Server-Rezept höchstens eins.
        let recipes = try context.fetch(FetchDescriptor<Recipe>())
        let ingredients = Dictionary(grouping: try context.fetch(FetchDescriptor<RecipeIngredient>()), by: \.recipeID)
        func signature(_ recipe: Recipe) -> String? {
            let title = normalized(recipe.title)
            guard !title.isEmpty else { return nil }
            let items = (ingredients[recipe.id] ?? []).map {
                [normalized($0.name), normalized($0.amount), normalized($0.unit)].joined(separator: "\u{1F}")
            }
            return ([title] + items.sorted()).joined(separator: "\u{1E}")
        }
        var serverRecipes: [String: [Recipe]] = [:]
        for recipe in ordered(recipes.filter { fromServer(.recipes, $0.id) }, created: \.createdAt, id: \.id) {
            if let signature = signature(recipe) { serverRecipes[signature, default: []].append(recipe) }
        }
        var recipeMap: [UUID: UUID] = [:]
        var replaced: [(local: Recipe, server: Recipe)] = []
        for recipe in ordered(recipes.filter { onlyHere(.recipes, $0.id) }, created: \.createdAt, id: \.id) {
            guard let signature = signature(recipe), let target = serverRecipes[signature]?.first else { continue }
            serverRecipes[signature]?.removeFirst()
            recipeMap[recipe.id] = target.id
            replaced.append((recipe, target))
        }

        guard !bookMap.isEmpty || !recipeMap.isEmpty else { return Result() }

        // Zuordnungen umhängen; dasselbe Paar nur einmal.
        var pairs: Set<String> = []
        for membership in ordered(try context.fetch(FetchDescriptor<RecipeBookMembership>()),
                                  created: \.createdAt, id: \.id) {
            if let recipe = recipeMap[membership.recipeID] { membership.recipeID = recipe }
            if let book = bookMap[membership.bookID] { membership.bookID = book }
            let pair = "\(SyncFormat.key(membership.bookID))/\(SyncFormat.key(membership.recipeID))"
            if !pairs.insert(pair).inserted { context.delete(membership) }
        }

        // „Gekocht“ in der Ernährung zeigt weiter auf das Rezept.
        let oldIDs = Dictionary(uniqueKeysWithValues: recipeMap.map { ($0.key.uuidString, $0.value.uuidString) })
        for entry in try context.fetch(FetchDescriptor<NutritionEntry>()) where entry.source == "recipe" {
            if let newID = oldIDs[entry.externalFoodID] { entry.externalFoodID = newID }
        }

        // Das lokale Rezept geht, mit Zutaten und Schritten; der Favorit bleibt.
        let steps = Dictionary(grouping: try context.fetch(FetchDescriptor<RecipeStep>()), by: \.recipeID)
        for (local, server) in replaced {
            if local.isFavorite, !server.isFavorite {
                server.isFavorite = true
                server.updatedAt = .now
            }
            ingredients[local.id]?.forEach(context.delete)
            steps[local.id]?.forEach(context.delete)
            context.delete(local)
        }
        for book in books where bookMap[book.id] != nil {
            context.delete(book)
        }
        try context.save()
        return Result(recipes: replaced.count, books: bookMap.count)
    }

    /// Klein geschrieben, ohne Leerzeichen, Unicode einheitlich zusammengesetzt.
    nonisolated static func normalized(_ text: String) -> String {
        String(text.precomposedStringWithCanonicalMapping.lowercased().unicodeScalars
            .filter { !CharacterSet.whitespacesAndNewlines.contains($0) })
    }
}
