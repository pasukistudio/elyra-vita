import SwiftUI

extension Color {
    /// Fester Farbwert je Darstellung, z. B. `Color(light: 0x0B4F54, dark: 0x0F4448)`.
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat(hex >> 16 & 255) / 255,
                green: CGFloat(hex >> 8 & 255) / 255,
                blue: CGFloat(hex & 255) / 255,
                alpha: 1
            )
        })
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

// MARK: - VitaPersonColor

/// Feste Farben der Personen im Punktekampf: Du immer petrol, die anderen
/// beginnen bei beere. Unabhängig von der Akzentfarbe.
enum VitaPersonColor {
    /// Reihenfolge für die anderen im Haushalt.
    private static let others: [VitaTone] = [.berry, .amber, .indigo, .coral, .blue]

    /// `members` in beliebiger Reihenfolge: Es zählt die Kennung, damit eine
    /// Farbe beim Umbenennen oder bei neuem Punktestand gleich bleibt.
    /// Ehemalige Mitglieder (nil) haben keinen eigenen Ton.
    static func tone(for user: UUID?, me: UUID?, members: [UUID]) -> VitaTone? {
        guard let user else { return nil }
        if user == me { return .petrol }
        let sorted = members.filter { $0 != me }.sorted { $0.uuidString < $1.uuidString }
        guard let index = sorted.firstIndex(of: user) else { return nil }
        return others[index % others.count]
    }
}
