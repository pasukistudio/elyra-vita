import SwiftData
import SwiftUI

extension RecipesView {
    func toggleFavorite(_ recipe: Recipe) {
        RecipeStore.toggleFavorite(recipe, in: modelContext)
    }

    func delete(_ recipe: Recipe) {
        if RecipeStore.delete(recipe, in: modelContext) {
            deletingRecipe = nil
        }
    }
}
