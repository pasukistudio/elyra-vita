import Foundation
import SwiftData

extension AddNutritionEntryView {
    func recentlyUsedEntry(for food: NutritionFood) -> NutritionEntry? {
        nutritionEntries.first {
            if !$0.externalFoodID.isEmpty {
                return $0.externalFoodID == food.id
            }
            return $0.foodName.localizedCaseInsensitiveCompare(food.name) == .orderedSame
        }
    }

    func isFavorite(_ food: NutritionFood) -> Bool {
        favoriteFoods.contains { $0.id == food.id }
    }

    func toggleFavorite(_ food: NutritionFood) {
        if let favorite = favoriteFoods.first(where: { $0.id == food.id }) {
            modelContext.delete(favorite)
            saveFavorites()
            return
        }

        // Treffer der Onlinesuche haben noch keine Nährwerte; ohne Nachladen
        // stünde der Favorit mit 0 kcal da.
        Task {
            guard let loaded = await withDetails(food), !isFavorite(loaded) else { return }
            modelContext.insert(FavoriteFood(food: loaded))
            saveFavorites()
        }
    }

    private func saveFavorites() {
        PersistenceErrorReporter.save(modelContext, operation: "Favorit ändern") { errorMessage = $0 }
    }
}
