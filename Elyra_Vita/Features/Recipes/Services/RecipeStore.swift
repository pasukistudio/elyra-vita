import Foundation
import SwiftData

/// Favorit, Rezeptbücher, Essen und Löschen eines Rezepts. Zutaten, Schritte und Zuordnungen zu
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

    /// Legt das Rezept in ein Buch oder nimmt es heraus, sofort gespeichert.
    static func setMembership(_ isMember: Bool, of recipeID: UUID, in bookID: UUID, context: ModelContext) {
        let existing = (try? context.fetch(FetchDescriptor<RecipeBookMembership>(
            predicate: #Predicate { $0.recipeID == recipeID && $0.bookID == bookID }
        ))) ?? []
        guard existing.isEmpty == isMember else { return }
        if isMember {
            context.insert(RecipeBookMembership(recipeID: recipeID, bookID: bookID))
        } else {
            existing.forEach(context.delete)
        }
        PersistenceErrorReporter.save(context, operation: "Rezeptbuch ändern")
    }

    /// Löscht ein Buch mit seinen Zuordnungen; die Rezepte bleiben.
    static func delete(_ book: RecipeBook, in context: ModelContext) {
        let bookID = book.id
        let memberships = (try? context.fetch(
            FetchDescriptor<RecipeBookMembership>(predicate: #Predicate { $0.bookID == bookID })
        )) ?? []
        memberships.forEach(context.delete)
        context.delete(book)
        PersistenceErrorReporter.save(context, operation: "Rezeptbuch löschen")
    }

    /// Bucht gegessene Portionen auf den Tag und zeigt den Hinweis mit
    /// „Rückgängig“. Ohne Portionen wird nichts gebucht. `false`, wenn das
    /// Speichern scheiterte (die Meldung kommt von dort).
    @discardableResult
    static func logEaten(_ recipe: Recipe, portions: Double, day: Date, in context: ModelContext) -> Bool {
        guard portions > 0 else { return true }
        let entry = NutritionEntry.eaten(recipe, portions: portions, date: BookingDay.timestamp(on: day))
        context.insert(entry)
        guard PersistenceErrorReporter.save(context, operation: "Rezept als gegessen eintragen") else { return false }
        VitaUndoToast.shared.show(
            BookingDayTitle.title("\(recipe.title) eingetragen", for: day), systemImage: "fork.knife"
        ) {
            guard entry.modelContext != nil, !entry.isDeleted else { return }
            context.delete(entry)
            PersistenceErrorReporter.save(context, operation: "Rezept-Eintrag zurücknehmen")
        }
        return true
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
