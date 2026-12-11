import SwiftUI

struct RecipeCardView: View {
    let recipe: Recipe

    /// Bildhöhe wächst mit der Schrift, damit Titel und Bild im Verhältnis bleiben.
    @ScaledMetric(relativeTo: .headline) private var imageHeight: CGFloat = 120

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(VitaPalette.recipes.vitaSymbolFill)
                .frame(height: min(imageHeight, 200))
                .overlay { recipeImage }
                .clipped()
            VStack(alignment: .leading, spacing: VitaSpacing.small) {
                Text(recipe.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                details
            }
            .padding(VitaSpacing.medium)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .vitaCardBackground()
        .clipShape(RoundedRectangle(cornerRadius: VitaMetrics.cardRadius, style: .continuous))
    }

    /// „30 Min · 540 kcal“ mit Symbolen wie im Prototyp; ohne Angaben die Portionen.
    @ViewBuilder
    private var details: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: VitaSpacing.medium) { detailItems }
            VStack(alignment: .leading, spacing: VitaSpacing.xxSmall) { detailItems }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    @ViewBuilder
    private var detailItems: some View {
        if recipe.prepMinutes > 0 {
            Label("\(recipe.prepMinutes) Min.", systemImage: "clock")
        }
        if recipe.caloriesPerServing > 0 {
            Label(VitaFormat.kcal(recipe.caloriesPerServing), systemImage: "flame")
        }
        if recipe.prepMinutes <= 0, recipe.caloriesPerServing <= 0 {
            Label("\(recipe.servings) Portionen", systemImage: "person.2")
        }
    }

    @ViewBuilder
    private var recipeImage: some View {
        if let url = URL(string: recipe.imageURL), !recipe.imageURL.isEmpty {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    placeholderImage
                }
            }
        } else {
            placeholderImage
        }
    }

    /// Weißes Symbol auf der Rezeptfarbe (etwa 3,1:1); als Grafik genügt 3:1 (WCAG 1.4.11).
    private var placeholderImage: some View {
        Image(systemName: "fork.knife")
            .font(.largeTitle.weight(.semibold))
            .foregroundStyle(.white)
            .accessibilityHidden(true)
    }
}
