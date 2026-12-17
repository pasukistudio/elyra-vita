import SwiftData
import SwiftUI

extension RecipeDetailView {
    func toggleFavorite() {
        RecipeStore.toggleFavorite(recipe, in: modelContext)
    }

    /// Schließt die Detailansicht zuerst und löscht danach, damit sie das
    /// gelöschte Rezept nicht mehr anzeigt.
    func deleteRecipe() {
        let context = modelContext
        let target = recipe
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            // Scheitert das Laden der Zutaten, bleibt das Rezept stehen
            // (früher verschwand es, und Zutaten und Schritte blieben verwaist).
            RecipeStore.delete(target, in: context)
        }
    }

    func logAsEaten(portions: Double) {
        // Mindestens eine halbe Portion (der Kochmodus erlaubt 0).
        modelContext.insert(NutritionEntry.eaten(
            recipe, portions: max(portions, 0.5), date: BookingDay.timestamp(on: bookingDay ?? .now)
        ))
        if PersistenceErrorReporter.save(modelContext, operation: "Rezept als gegessen eintragen") {
            confirmationMessage = "Das Rezept wurde als gegessen eingetragen."
        }
    }
}
