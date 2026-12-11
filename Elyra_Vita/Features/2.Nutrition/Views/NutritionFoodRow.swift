import SwiftUI

struct NutritionFoodRow: View {
    let food: NutritionFood
    let accentColor: Color
    let isFavorite: Bool

    var body: some View {
        HStack {
            Image(systemName: "fork.knife")
                .foregroundStyle(accentColor)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(food.name)
                    .foregroundStyle(.primary)
                if food.needsDetails, !food.brand.isEmpty {
                    Text(food.brand)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if isFavorite {
                Image(systemName: "star.fill")
                    .foregroundStyle(VitaPalette.favorite)
                    .accessibilityLabel("Favorit")
            }
            if food.needsDetails {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            } else {
                // Rezepte und Portionen sind intern pro 100 "Portionen" gespeichert.
                if food.unit == "portion" {
                    Text(food.caloriesPer100 / 100, format: .number.precision(.fractionLength(0)))
                        .foregroundStyle(.secondary)
                    Text("kcal/Portion")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(food.caloriesPer100, format: .number.precision(.fractionLength(0)))
                        .foregroundStyle(.secondary)
                    Text("kcal/100 \(food.unit)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .contentShape(Rectangle())
    }
}
