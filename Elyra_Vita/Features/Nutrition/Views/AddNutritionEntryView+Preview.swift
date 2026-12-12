import SwiftData
import SwiftUI

#Preview {
    AddNutritionEntryView(selectedDate: .now)
        .environment(\.elyraAccentColor, .orange)
        .modelContainer(for: [NutritionEntry.self, CustomFood.self, FavoriteFood.self], inMemory: true)
}
