import SwiftData
import SwiftUI

#Preview("HealthTrendView") {
    NavigationStack {
        HealthTrendView(metric: .steps)
    }
    .modelContainer(for: [WaterEntry.self, WeightEntry.self, NutritionEntry.self], inMemory: true)
}
