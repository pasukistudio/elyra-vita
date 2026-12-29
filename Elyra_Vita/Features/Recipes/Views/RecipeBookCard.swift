import SwiftUI

/// Rezeptbuch als flache Karte: zarter Ton, links der schmale farbige Rücken.
struct RecipeBookCard: View {
    let name: String
    let count: Int
    let tone: VitaTone
    let symbol: RecipeSymbol
    var isShared = false
    @ScaledMetric(relativeTo: .subheadline) private var scale = 1.0

    /// Reihum, damit nebeneinander nie zwei gleiche Bücher stehen. Bernstein
    /// gehört den Favoriten.
    static func tone(at index: Int) -> VitaTone {
        let tones: [VitaTone] = [.coral, .petrol, .berry, .green, .blue]
        return tones[index % tones.count]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                RecipeSymbolView(symbol: symbol, size: 20)
                Spacer(minLength: 0)
                if isShared { Image(systemName: "person.2.fill").font(.footnote) }
            }
            .foregroundStyle(tone.text)
            .frame(height: 24)
            .padding(.bottom, VitaSpacing.small)
            Spacer(minLength: 0)
            Text(name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.primary)
                .multilineTextAlignment(.leading)
                .lineLimit(3)
            Text(RecipeText.recipes(count))
                .font(.footnote)
                .foregroundStyle(VitaPalette.quietText)
        }
        .padding(.leading, 18)
        .padding(.trailing, 10)
        .padding(.vertical, VitaSpacing.medium)
        .frame(width: 150 * min(scale, 1.7), alignment: .leading)
        .frame(minHeight: 96, maxHeight: .infinity)
        .background(tone.header)
        .overlay(alignment: .leading) { tone.solid.frame(width: 6) }
        .clipShape(shape)
        .contentShape(shape)
        .contentShape(.contextMenuPreview, shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rezeptbuch \(name), \(RecipeText.recipes(count))\(isShared ? ", geteilt mit deinem Haushalt" : "")")
        .accessibilityAddTraits(.isButton)
    }

    private var shape: some Shape {
        UnevenRoundedRectangle(
            topLeadingRadius: 5, bottomLeadingRadius: 5, bottomTrailingRadius: 16, topTrailingRadius: 16,
            style: .continuous
        )
    }
}
