import SwiftUI

struct RecipeCardView: View {
    let recipe: Recipe

    private var details: String {
        var parts: [String] = []
        if recipe.prepMinutes > 0 {
            parts.append("\(recipe.prepMinutes) Min.")
        }
        if recipe.caloriesPerServing > 0 {
            parts.append("\(Int(recipe.caloriesPerServing.rounded())) kcal")
        }
        return parts.isEmpty ? "\(recipe.servings) Portionen" : parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VitaPalette.recipes.opacity(0.14)
                .frame(height: 128)
                .overlay { recipeImage }
                .clipped()
            VStack(alignment: .leading, spacing: 3) {
                Text(recipe.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                Text(details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: VitaMetrics.cardRadius, style: .continuous))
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

    private var placeholderImage: some View {
        Image(systemName: "fork.knife")
            .font(.title)
            .foregroundStyle(VitaPalette.recipes)
    }
}
