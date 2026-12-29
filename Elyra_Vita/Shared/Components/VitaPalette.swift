import SwiftUI
import UIKit

// Gehört zum iPhone und zur Uhr: hier nur, was es auf beiden gibt.

// MARK: - Farbsystem

/// Feste Bedeutungsfarben: jeder Bereich hat überall dieselbe Farbe.
/// Auf dem iPhone und der Uhr kommen feste Töne für Schrift und Flächen aus `VitaTone`.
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
}

// MARK: - Karte, Grund und Nebentext

extension VitaPalette {
    static let backgroundHex: (light: UInt32, dark: UInt32) = (0xF1F5F5, 0x0C1415)
    static let cardHex: (light: UInt32, dark: UInt32) = (0xFFFFFF, 0x192324)

    static let background = Color(light: backgroundHex.light, dark: backgroundHex.dark)
    static let card = Color(light: cardHex.light, dark: cardHex.dark)
    /// Nebentext mit mindestens 4,5:1 auf Karte und Seitengrund.
    static let quietText = Color(light: 0x56646A, dark: 0xA6B4B6)
}

extension Color {
    /// Fester Farbwert je Darstellung, z. B. `Color(light: 0x0B4F54, dark: 0x0F4448)`.
    /// Die Uhr ist immer dunkel und nimmt den dunklen Wert.
    init(light: UInt32, dark: UInt32) {
        #if os(watchOS)
        self.init(uiColor: UIColor(hex: dark))
        #else
        self.init(uiColor: UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? dark : light) })
        #endif
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat(hex >> 16 & 255) / 255,
            green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255,
            alpha: 1
        )
    }
}

// MARK: - VitaTone

/// Die sieben festen Töne der Bereiche, unabhängig von der Akzentfarbe.
/// Alle Schrift- und Symbolfarben erreichen auf Karte und Feld 4,5:1.
enum VitaTone: String, CaseIterable, Identifiable {
    case petrol, coral, blue, amber, green, berry, indigo

    var id: Self { self }

    // Feste Bedeutung der Bereiche
    static let food = coral
    static let water = blue
    static let weight = amber
    static let habits = green
    static let tasks = indigo
    static let shopping = petrol
    /// Erledigt ist überall grün.
    static let done = green

    /// Text und Symbole auf Karten und Feldern.
    var text: Color {
        switch self {
        case .petrol: Color(light: 0x0A6E73, dark: 0x5CC4C6)
        case .coral: Color(light: 0xB8412A, dark: 0xF59A7E)
        case .blue: Color(light: 0x0B6C93, dark: 0x6CC5E6)
        case .amber: Color(light: 0x8A5600, dark: 0xF0B95C)
        case .green: Color(light: 0x1B7350, dark: 0x6ED1A4)
        case .berry: Color(light: 0x96386A, dark: 0xEE9BC2)
        case .indigo: Color(light: 0x4654A0, dark: 0xA3B0F0)
        }
    }

    /// Volle Fläche unter weißem Symbol.
    var solid: Color {
        switch self {
        case .petrol: Color(light: 0x0F7F84, dark: 0x1B8387)
        case .coral: Color(light: 0xD5583B, dark: 0xCF5A3E)
        case .blue: Color(light: 0x1B8DB8, dark: 0x1E86AE)
        case .amber: Color(light: 0xBF7A10, dark: 0xB4750F)
        case .green: Color(light: 0x2A9166, dark: 0x278A61)
        case .berry: Color(light: 0xB14C80, dark: 0xAE4C80)
        case .indigo: Color(light: 0x5968BC, dark: 0x5C6AC0)
        }
    }

    /// Zarte Fläche unter einem Symbol oder Knopf.
    var field: Color {
        switch self {
        case .petrol: Color(light: 0xDBEDED, dark: 0x153A3C)
        case .coral: Color(light: 0xFBE4DD, dark: 0x44271F)
        case .blue: Color(light: 0xDAEFF7, dark: 0x15364A)
        case .amber: Color(light: 0xFBEACB, dark: 0x40300F)
        case .green: Color(light: 0xDBF1E5, dark: 0x173B2C)
        case .berry: Color(light: 0xF6E1EB, dark: 0x43233A)
        case .indigo: Color(light: 0xE3E8F6, dark: 0x262E50)
        }
    }

    /// Grund der Kopfkarte einer Seite, etwas satter als das Feld.
    var header: Color { Color(light: headerHex.light, dark: headerHex.dark) }

    var headerHex: (light: UInt32, dark: UInt32) {
        switch self {
        case .petrol: (0xCBE6E6, 0x153A3C)
        case .coral: (0xFBE4DD, 0x44271F)
        case .blue: (0xDAEFF7, 0x15364A)
        case .amber: (0xFBEACB, 0x40300F)
        case .green: (0xC8E9D7, 0x173B2C)
        case .berry: (0xF6E1EB, 0x43233A)
        case .indigo: (0xDAE1F7, 0x262E50)
        }
    }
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
