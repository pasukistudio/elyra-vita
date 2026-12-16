import SwiftData
import SwiftUI

extension RecipeDetailView {
    func toggleFavorite() {
        recipe.isFavorite.toggle()
        recipe.updatedAt = .now
        _ = PersistenceErrorReporter.save(modelContext, operation: "Rezeptfavorit ändern")
    }

    /// Schließt die Detailansicht zuerst und löscht danach, damit sie das
    /// gelöschte Rezept nicht mehr anzeigt.
    func deleteRecipe() {
        let context = modelContext
        let recipeID = recipe.id
        let target = recipe
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            let ingredients = (try? context.fetch(FetchDescriptor<RecipeIngredient>())) ?? []
            let steps = (try? context.fetch(FetchDescriptor<RecipeStep>())) ?? []
            let memberships = (try? context.fetch(FetchDescriptor<RecipeBookMembership>())) ?? []
            ingredients.filter { $0.recipeID == recipeID }.forEach { context.delete($0) }
            steps.filter { $0.recipeID == recipeID }.forEach { context.delete($0) }
            memberships.filter { $0.recipeID == recipeID }.forEach { context.delete($0) }
            context.delete(target)
            _ = PersistenceErrorReporter.save(context, operation: "Rezept löschen")
        }
    }

    func logAsEaten(portions: Double) {
        let multiplier = max(portions, 0.5)
        modelContext.insert(NutritionEntry(
            foodName: recipe.title,
            mealType: .suggested(),
            amount: multiplier,
            unit: "portion",
            calories: recipe.caloriesPerServing * multiplier,
            proteinGrams: recipe.proteinPerServing * multiplier,
            carbohydratesGrams: recipe.carbohydratesPerServing * multiplier,
            fatGrams: recipe.fatPerServing * multiplier,
            date: BookingDay.timestamp(on: bookingDay ?? .now),
            source: "recipe",
            externalFoodID: recipe.id.uuidString
        ))
        if PersistenceErrorReporter.save(modelContext, operation: "Rezept als gegessen eintragen") {
            confirmationMessage = "Das Rezept wurde als gegessen eingetragen."
        }
    }
}
