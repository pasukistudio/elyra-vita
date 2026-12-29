import SwiftUI
import UIKit

// Gehört zum iPhone und zur Uhr: hier nur, was es auf beiden gibt.

// MARK: - Farbsystem

/// Feste Bedeutungsfarben: jeder Bereich hat überall dieselbe Farbe.
/// Auf dem iPhone kommen feste Töne für Schrift und Flächen aus `VitaTone`.
///
/// Diese Farben sind für Flächen, Balken, Ringe und Symbole gedacht. Als
/// Schriftfarbe `vitaReadable` anhängen (z. B. `VitaPalette.calories.vitaReadable`),
/// sonst ist Orange, Gelb oder Cyan auf Weiß nicht lesbar.
enum VitaPalette {
    // Ernährung
    static let calories = Color.orange
    static let protein = Color.pink
    static let carbohydrates = Color.yellow
    static let fat = Color.teal
    static let water = Color.cyan
    static let recipes = Color(red: 0.95, green: 0.40, blue: 0.30)
    static let favorite = Color.yellow

    // Körper und Bewegung
    static let weight = Color.purple
    static let health = Color.red
    static let steps = Color.green
    static let distance = Color.cyan
    static let energy = Color.orange
    static let sleep = Color.indigo

    // Planen
    static let habits = Color.green
    static let tasks = Color.indigo
    static let shopping = Color.mint
    static let streak = Color.orange
}

// MARK: - Kontrast

/// Kontrastberechnung nach WCAG 2.1 (relative Leuchtdichte).
enum VitaContrast {
    /// Mindestkontrast für normalen Text.
    static let minimumText: Double = 4.5

    /// Fast Schwarz statt reinem Schwarz: wirkt auf hellen Farben ruhiger.
    static let darkText = UIColor(white: 0.08, alpha: 1)

    static func luminance(_ color: UIColor) -> Double {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return 0 }
        func linear(_ value: CGFloat) -> Double {
            let channel = min(max(Double(value), 0), 1)
            return channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    static func ratio(_ first: UIColor, _ second: UIColor) -> Double {
        let a = luminance(first)
        let b = luminance(second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// Weiß, wenn es auf `background` ausreichend lesbar ist, sonst fast Schwarz.
    /// Beispiele: Hausfarbe hell → Weiß (5:1), Hausfarbe dunkel, Türkis, Gelb,
    /// Orange → Schwarz.
    static func foreground(on background: UIColor) -> UIColor {
        let white = UIColor.white
        if ratio(white, background) >= minimumText { return white }
        return ratio(white, background) >= ratio(darkText, background) ? white : darkText
    }

    /// Fläche für weiße Symbole: `color` wird nur so weit abgedunkelt, dass Weiß
    /// darauf 3:1 erreicht (WCAG 1.4.11 für Grafiken).
    static func symbolFill(_ color: UIColor) -> UIColor {
        readable(color, on: .white, minimum: 3)
    }

    /// Dunkelt (heller Hintergrund) oder hellt (dunkler Hintergrund) `color`
    /// so weit ab, bis sie als Schrift `minimum` erreicht. Lesbare Farben bleiben unverändert.
    static func readable(_ color: UIColor, on background: UIColor, minimum: Double = minimumText) -> UIColor {
        guard ratio(color, background) < minimum else { return color }
        let target: UIColor = luminance(background) > 0.4 ? .black : .white
        var candidate = color
        for step in 1 ... 20 {
            candidate = mix(color, target, amount: CGFloat(step) * 0.05)
            if ratio(candidate, background) >= minimum { break }
        }
        return candidate
    }

    private static func mix(_ first: UIColor, _ second: UIColor, amount: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        first.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        second.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(
            red: r1 + (r2 - r1) * amount,
            green: g1 + (g2 - g1) * amount,
            blue: b1 + (b2 - b1) * amount,
            alpha: a1
        )
    }
}
