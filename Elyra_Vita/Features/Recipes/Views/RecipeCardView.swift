import SwiftUI

/// Karte im Rezepte-Raster: Bild oder ruhiger Platzhalter, Titel (zwei Zeilen), Zeit und Kalorien.
struct RecipeCardView: View {
    let recipe: Recipe

    /// Bildhöhe wächst mit der Schrift, damit Titel und Bild im Verhältnis bleiben.
    @ScaledMetric(relativeTo: .headline) private var imageHeight: CGFloat = 110
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RecipeImageView(imageURL: recipe.imageURL, appearance: RecipeAppearance(recipe), symbolFont: .largeTitle)
                .frame(height: min(imageHeight, 160))
                .frame(maxWidth: .infinity)
                .clipped()
                .overlay(alignment: .topTrailing) {
                    if recipe.isFavorite {
                        RecipeFavoriteBadge()
                            .padding(VitaSpacing.small)
                    }
                }
            VStack(alignment: .leading, spacing: VitaSpacing.small) {
                Text(recipe.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    // Im Raster reserviert der Titel zwei Zeilen, damit alle Karten gleich hoch sind;
                    // bei sehr großer Schrift (eine Spalte) ist das nicht nötig.
                    .lineLimit(
                        dynamicTypeSize.isAccessibilitySize ? 3 : 2,
                        reservesSpace: !dynamicTypeSize.isAccessibilitySize
                    )
                    .multilineTextAlignment(.leading)
                RecipeFacts(recipe: recipe)
            }
            .padding(VitaSpacing.medium)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .vitaCardBackground()
        .clipShape(RoundedRectangle(cornerRadius: VitaMetrics.cardRadius, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: VitaMetrics.cardRadius, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// Zeile in der Listenansicht.
struct RecipeRowView: View {
    let recipe: Recipe
    @ScaledMetric(relativeTo: .body) private var thumbnail: CGFloat = 44

    var body: some View {
        HStack(spacing: VitaSpacing.medium) {
            RecipeImageView(imageURL: recipe.imageURL, appearance: RecipeAppearance(recipe), symbolFont: .body)
                .frame(width: min(thumbnail, 64), height: min(thumbnail, 64))
                .clipShape(RoundedRectangle(cornerRadius: VitaMetrics.innerRadius * 0.75, style: .continuous))
            VStack(alignment: .leading, spacing: VitaSpacing.xxSmall) {
                HStack(spacing: VitaSpacing.xSmall) {
                    Text(recipe.title)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    if recipe.isFavorite {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(VitaPalette.favorite.vitaReadable)
                            .accessibilityLabel("Favorit")
                    }
                }
                RecipeFacts(recipe: recipe)
            }
            Spacer(minLength: VitaSpacing.small)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, VitaSpacing.page)
        .padding(.vertical, VitaSpacing.medium)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// „30 Min. · 540 kcal“ mit Symbolen; ohne Angaben die Portionen.
struct RecipeFacts: View {
    let recipe: Recipe

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: VitaSpacing.medium) { items }
            VStack(alignment: .leading, spacing: VitaSpacing.xxSmall) { items }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    @ViewBuilder
    private var items: some View {
        if recipe.prepMinutes > 0 {
            Label("\(recipe.prepMinutes) Min.", systemImage: "clock")
        }
        if recipe.caloriesPerServing > 0 {
            Label(VitaFormat.kcal(recipe.caloriesPerServing), systemImage: "flame")
        }
        if recipe.prepMinutes <= 0, recipe.caloriesPerServing <= 0 {
            Label(recipe.servings == 1 ? "1 Portion" : "\(recipe.servings) Portionen", systemImage: "person.2")
        }
    }
}

/// Stern für Favoriten: weiß auf dunklem Kreis, damit er auf hellen Bildern wie auf
/// dem Platzhalter sichtbar bleibt.
struct RecipeFavoriteBadge: View {
    var body: some View {
        Image(systemName: "star.fill")
            .font(.caption.weight(.bold))
            .foregroundStyle(.white)
            .padding(VitaSpacing.xSmall + 1)
            .background(.black.opacity(0.45), in: Circle())
            .accessibilityLabel("Favorit")
    }
}

/// Rezeptbild aus der URL oder ein ruhiger Platzhalter (Verlauf in der Rezeptfarbe mit weißem Symbol).
struct RecipeImageView: View {
    let imageURL: String
    var appearance: RecipeAppearance = .standard
    var symbolFont: Font = .largeTitle

    var body: some View {
        ZStack {
            Rectangle().fill(appearance.gradient)
            if let url = URL(string: imageURL), !imageURL.isEmpty {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        placeholderSymbol
                    }
                }
            } else {
                placeholderSymbol
            }
        }
        .accessibilityHidden(true)
    }

    private var placeholderSymbol: some View {
        Image(systemName: appearance.symbol)
            .font(symbolFont.weight(.semibold))
            .foregroundStyle(.white)
    }
}
