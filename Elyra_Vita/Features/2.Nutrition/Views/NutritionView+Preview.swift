import SwiftData
import SwiftUI

#Preview("NutritionView") {
    NutritionView()
            .environment(\.elyraAccentColor, .orange)
        .modelContainer(
            for: [NutritionEntry.self, CustomFood.self, FavoriteFood.self],
            inMemory: true
        )
}
