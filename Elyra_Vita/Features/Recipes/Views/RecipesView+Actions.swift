import SwiftData
import SwiftUI

extension RecipesView {
    func toggleFavorite(_ recipe: Recipe) {
        recipe.isFavorite.toggle()
        recipe.updatedAt = .now
        _ = PersistenceErrorReporter.save(modelContext, operation: "Rezeptfavorit ändern")
    }

    func delete(_ recipe: Recipe) {
        if RecipeStore.delete(recipe, in: modelContext) {
            deletingRecipe = nil
        }
    }
}
