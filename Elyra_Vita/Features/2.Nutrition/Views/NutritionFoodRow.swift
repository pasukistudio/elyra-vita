import SwiftUI

/// Zeile eines Lebensmittels in der Suche: Name, Marke und Makros links,
/// Kilokalorien rechts.
struct NutritionFoodRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let food: NutritionFood
    let accentColor: Color
    let isFavorite: Bool
    /// Kennzeichen der Quelle; steht nur in Trefferlisten.
    var origin: FoodOrigin?

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: VitaSpacing.xxSmall))
            : AnyLayout(HStackLayout(spacing: VitaSpacing.medium))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: VitaSpacing.xSmall) {
                    Text(food.name)
                        .foregroundStyle(Color.primary)
                        .multilineTextAlignment(.leading)
                    if isFavorite {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(VitaPalette.favorite)
                            .accessibilityLabel("Favorit")
                    }
                }
                if let detail = Self.detail(for: food) {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                }
                if let origin {
                    Text(origin.title)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                }
            }
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: VitaSpacing.small)
            }
            if food.needsDetails {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: VitaSpacing.xxSmall) {
                    Text(VitaFormat.number(Self.calories(for: food)))
                        .font(.body.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.primary)
                    Text("kcal")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// Rezepte und Portionen sind intern pro 100 „Portionen“ gespeichert.
    static func calories(for food: NutritionFood) -> Double {
        food.unit == "portion" ? food.caloriesPer100 / 100 : food.caloriesPer100
    }

    /// „Marke · E 13 · K 59 · F 7 pro 100 g“; ohne Nährwerte nur die Marke.
    static func detail(for food: NutritionFood) -> String? {
        if food.needsDetails {
            return food.brand.isEmpty ? nil : food.brand
        }
        let divisor = food.unit == "portion" ? 100.0 : 1
        let macros = [
            "E \(VitaFormat.number(food.proteinPer100 / divisor))",
            "K \(VitaFormat.number(food.carbohydratesPer100 / divisor))",
            "F \(VitaFormat.number(food.fatPer100 / divisor))",
        ].joined(separator: " · ")
        let basis = food.unit == "portion" ? "pro Portion" : "pro 100 \(food.inputUnitSymbol)"
        let text = "\(macros) \(basis)"
        return food.brand.isEmpty ? text : "\(food.brand) · \(text)"
    }
}
