import SwiftUI

/// Kopfkarte der Seite: ein Vorschlag für heute Abend, auf dem Foto des Gerichts
/// oder in seiner Farbstimmung.
struct RecipeIdeaCard: View {
    let recipe: Recipe
    let route: RecipeRoute
    let onNext: () -> Void
    @Environment(\.vitaAccent) private var accent
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        RecipePhotoReader(imageURL: recipe.imageURL) { photo in
            card(photo)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recipes.idea")
    }

    private func card(_ photo: Image?) -> some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let ink = photo == nil ? RecipeMood.ink : .white
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Idee für heute Abend")
                    .font(.subheadline.weight(.medium))
                Text(recipe.title)
                    .font(.title.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, VitaSpacing.xxSmall)
                Text(RecipeText.summary(recipe))
                    .font(.subheadline)
                    .padding(.top, 2)
            }
            .accessibilityElement(children: .combine)
            .padding(.trailing, isLarge ? 0 : 92)
            Spacer(minLength: 18)
            let layout = isLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                NavigationLink(value: route) { Text("Rezept ansehen") }
                    .buttonStyle(RecipeCoverButtonStyle(text: accent.buttonText, fill: accent.button))
                    .accessibilityIdentifier("recipes.idea.open")
                Button("Andere Idee", action: onNext)
                    .buttonStyle(RecipeCoverButtonStyle(
                        text: photo == nil ? ink : .primary, fill: VitaPalette.card.opacity(photo == nil ? 0.72 : 0.94)
                    ))
                    .accessibilityIdentifier("recipes.idea.next")
            }
        }
        .foregroundStyle(ink)
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 196, alignment: .leading)
        .background {
            RecipeCover(photo: photo, appearance: RecipeAppearance(recipe), plate: isLarge ? nil : 76, alignment: .topTrailing)
                .overlay {
                    // Unter der Schrift dunkel genug für Weiß auf jedem Foto, rechts bleibt das Gericht frei.
                    if photo != nil {
                        LinearGradient(
                            stops: [
                                .init(color: .black.opacity(0.68), location: 0),
                                .init(color: .black.opacity(0.56), location: 0.7),
                                .init(color: .black.opacity(isLarge ? 0.56 : 0.06), location: 1),
                            ],
                            startPoint: .leading, endPoint: .trailing
                        )
                    }
                }
                .accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: VitaMetrics.cardRadius, style: .continuous))
    }
}

/// Knopf auf Foto oder Farbstimmung, 44 pt hoch.
private struct RecipeCoverButtonStyle: ButtonStyle {
    let text: Color
    let fill: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(text)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(fill, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}
