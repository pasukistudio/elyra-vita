import SwiftUI

/// Karte im Raster: Foto oder Farbstimmung, Name, Zeit und Kalorien.
struct RecipeCardView: View {
    let recipe: Recipe

    /// Bildhöhe wächst mit der Schrift, damit Titel und Bild im Verhältnis bleiben.
    @ScaledMetric(relativeTo: .headline) private var imageHeight: CGFloat = 112
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        VStack(alignment: .leading, spacing: 0) {
            RecipeImageView(imageURL: recipe.imageURL, appearance: RecipeAppearance(recipe))
                .frame(height: min(imageHeight, 160))
                .overlay(alignment: .topTrailing) {
                    if recipe.isFavorite {
                        RecipeFavoriteBadge()
                            .padding(VitaSpacing.small)
                    }
                }
            VStack(alignment: .leading, spacing: VitaSpacing.xxSmall) {
                Text(recipe.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    // Im Raster reserviert der Titel zwei Zeilen, damit alle Karten gleich hoch
                    // sind; bei sehr großer Schrift (eine Spalte) ist das nicht nötig.
                    .lineLimit(isLarge ? 6 : 2, reservesSpace: !isLarge)
                    .multilineTextAlignment(.leading)
                RecipeFacts(recipe: recipe)
            }
            .padding(VitaSpacing.medium)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(VitaPalette.card)
        .clipShape(RoundedRectangle(cornerRadius: VitaMetrics.cardRadius, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: VitaMetrics.cardRadius, style: .continuous))
        .accessibilityElement(children: .combine)
        // Als Wert, damit zuerst der Name vorgelesen wird.
        .accessibilityValue(recipe.isFavorite ? "Favorit" : "")
        .accessibilityAddTraits(.isButton)
    }
}

/// Zeile in der Listenansicht.
struct RecipeRowView: View {
    let recipe: Recipe
    @ScaledMetric(relativeTo: .body) private var thumbnail: CGFloat = 48

    var body: some View {
        let side = min(thumbnail, 64)
        HStack(spacing: VitaSpacing.medium) {
            RecipeImageView(imageURL: recipe.imageURL, appearance: RecipeAppearance(recipe), plate: side * 0.8)
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: side * 0.29, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: VitaSpacing.xSmall) {
                    Text(recipe.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color.primary)
                        .multilineTextAlignment(.leading)
                    if recipe.isFavorite {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(VitaTone.amber.text)
                            .accessibilityLabel("Favorit")
                    }
                }
                RecipeFacts(recipe: recipe)
            }
            Spacer(minLength: VitaSpacing.small)
            VitaChevron()
        }
        .padding(.horizontal, VitaSpacing.page)
        .padding(.vertical, VitaSpacing.small)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// „30 Min.“ und „540 kcal“ mit Symbolen; ohne Angaben die Portionen.
struct RecipeFacts: View {
    let recipe: Recipe

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: VitaSpacing.small) { items }
            VStack(alignment: .leading, spacing: VitaSpacing.xxSmall) { items }
        }
        .font(.footnote)
        .labelIconToTitleSpacing(VitaSpacing.xxSmall)
        .foregroundStyle(VitaPalette.quietText)
        .lineLimit(1)
    }

    @ViewBuilder
    private var items: some View {
        if recipe.prepMinutes > 0 {
            Label("\(recipe.prepMinutes) Min.", systemImage: "clock")
                .accessibilityLabel(RecipeText.minutes(recipe.prepMinutes))
        }
        if recipe.caloriesPerServing > 0 {
            Label(VitaFormat.kcal(recipe.caloriesPerServing), systemImage: "flame")
        }
        if recipe.prepMinutes <= 0, recipe.caloriesPerServing <= 0 {
            Label(RecipeText.servings(recipe.servings), systemImage: "person.2")
        }
    }
}

/// Angaben in Worten.
enum RecipeText {
    static func servings(_ count: Int) -> String { count == 1 ? "1 Portion" : "\(count) Portionen" }
    static func minutes(_ count: Int) -> String { count == 1 ? "1 Minute" : "\(count) Minuten" }
    static func recipes(_ count: Int) -> String { count == 1 ? "1 Rezept" : "\(count) Rezepte" }
    static func ingredients(_ count: Int) -> String { count == 1 ? "1 Zutat" : "\(count) Zutaten" }

    /// „40 Minuten, 2 Portionen“
    static func summary(_ recipe: Recipe) -> String {
        [recipe.prepMinutes > 0 ? minutes(recipe.prepMinutes) : nil, servings(max(recipe.servings, 1))]
            .compactMap(\.self).joined(separator: ", ")
    }
}

/// Stern für Favoriten: weiß auf dunklem Kreis, damit er auf jedem Foto und auf
/// der Farbstimmung sichtbar bleibt.
struct RecipeFavoriteBadge: View {
    var body: some View {
        Image(systemName: "star.fill")
            .font(.caption.weight(.bold))
            .foregroundStyle(.white)
            .padding(VitaSpacing.xSmall + 1)
            .background(.black.opacity(0.45), in: Circle())
            .accessibilityHidden(true)
    }
}
