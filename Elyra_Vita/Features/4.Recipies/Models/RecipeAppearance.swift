import SwiftUI

/// Farbe und Symbol eines Rezepts, stabil aus der Rezept-ID abgeleitet.
/// Es wird nichts gespeichert; dasselbe Rezept sieht deshalb immer gleich aus.
struct RecipeAppearance: Equatable {
    let color: Color
    let symbol: String

    private static let colors: [Color] = [
        Color(red: 0.95, green: 0.40, blue: 0.30), // Koralle
        .orange,
        Color(red: 0.85, green: 0.62, blue: 0.10), // Senf
        .green,
        .teal,
        .blue,
        .indigo,
        .purple,
        .pink,
        .brown,
    ]

    private static let symbols: [String] = [
        "fork.knife", "frying.pan", "carrot", "leaf", "fish", "birthday.cake",
        "cup.and.saucer", "takeoutbag.and.cup.and.straw", "flame", "mug",
    ]

    /// Standard ohne Rezept (z. B. im Editor vor dem Speichern).
    static let standard = RecipeAppearance(color: VitaPalette.recipes, symbol: "fork.knife")

    init(color: Color, symbol: String) {
        self.color = color
        self.symbol = symbol
    }

    init(id: UUID) {
        // Eigene Summe über die Bytes, denn `hashValue` ist je Start verschieden.
        let bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        let color = bytes.enumerated().reduce(0) { $0 &+ ($1.offset + 1) &* Int($1.element) }
        let symbol = bytes.reversed().enumerated().reduce(0) { $0 &+ ($1.offset + 3) &* Int($1.element) }
        self.init(
            color: Self.colors[color % Self.colors.count],
            symbol: Self.symbols[(symbol / 3) % Self.symbols.count]
        )
    }

    init(_ recipe: Recipe) {
        self.init(id: recipe.id)
    }

    /// Verlauf für Bild und Kopf; weißes Symbol erreicht darauf mindestens 3:1.
    var gradient: LinearGradient {
        let fill = color.vitaSymbolFill
        return LinearGradient(
            colors: [fill, fill.mix(with: .black, by: 0.28)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}
