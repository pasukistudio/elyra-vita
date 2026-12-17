import Foundation
import SwiftData

/// Favorit und Löschen eines Rezepts. Zutaten, Schritte und Zuordnungen zu
/// Rezeptbüchern hängen nur über `recipeID` am Rezept; ohne sie mitzulöschen
/// blieben sie verwaist in der Datenbank.
@MainActor
enum RecipeStore {
    /// Favorit an oder aus, sofort gespeichert.
    static func toggleFavorite(_ recipe: Recipe, in context: ModelContext) {
        recipe.isFavorite.toggle()
        recipe.updatedAt = .now
        PersistenceErrorReporter.save(context, operation: "Rezeptfavorit ändern")
    }

    /// Markiert Zutaten, Schritte und Zuordnungen des Rezepts zum Löschen.
    /// Wirft, wenn sie sich nicht laden lassen; dann ist nichts markiert.
    static func deleteRelatedData(of recipeID: UUID, in context: ModelContext) throws {
        let ingredients = try context.fetch(FetchDescriptor<RecipeIngredient>(predicate: #Predicate { $0.recipeID == recipeID }))
        let steps = try context.fetch(FetchDescriptor<RecipeStep>(predicate: #Predicate { $0.recipeID == recipeID }))
        let memberships = try context.fetch(
            FetchDescriptor<RecipeBookMembership>(predicate: #Predicate { $0.recipeID == recipeID })
        )
        ingredients.forEach(context.delete)
        steps.forEach(context.delete)
        memberships.forEach(context.delete)
    }

    /// Löscht das Rezept mit allem, was dazugehört, und speichert. Scheitert
    /// das Laden oder Speichern, bleibt alles, wie es war (kein Rezept ohne
    /// seine Zutaten, keine verwaisten Zutaten).
    @discardableResult
    static func delete(_ recipe: Recipe, in context: ModelContext, onError: ((String) -> Void)? = nil) -> Bool {
        do {
            try deleteRelatedData(of: recipe.id, in: context)
        } catch {
            context.rollback()
            if let onError {
                onError(error.localizedDescription)
            } else {
                NotificationCenter.default.post(name: .persistenceError, object: error.localizedDescription)
            }
            return false
        }
        context.delete(recipe)
        return PersistenceErrorReporter.save(context, operation: "Rezept löschen", onError: onError)
    }
}
