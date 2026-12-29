@testable import Elyra_Vita
import PasukiUI
import SwiftUI
import XCTest

/// Akzentregel in OKLCH, feste Töne und die Rechnungen der Bausteine.
@MainActor
final class VitaAccentTests: XCTestCase {
    private func hex(_ color: Color, _ style: UIUserInterfaceStyle) -> UInt32 {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
            .getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return [red, green, blue].reduce(0) { $0 << 8 | UInt32(($1 * 255).rounded()) }
    }

    private func assertAccent(_ accent: VitaAccent, _ light: UInt32, _ dark: UInt32, _ ring: UInt32,
                              _ name: String, line: UInt = #line) {
        XCTAssertEqual(hex(accent.card, .light), light, "\(name) hell", line: line)
        XCTAssertEqual(hex(accent.card, .dark), dark, "\(name) dunkel", line: line)
        XCTAssertEqual(hex(accent.ring, .light), ring, "\(name) Ring", line: line)
    }

    // MARK: Tabelle aus dem Entwurf

    func testPresetsMatchTheTable() {
        let table: [(AppAccentColor, UInt32, UInt32, UInt32)] = [
            (.red, 0x932C23, 0x782B23, 0xFFBFB5),
            (.orange, 0x7D4600, 0x693B01, 0xF7C69B),
            (.green, 0x006824, 0x0C5721, 0xAEE0B3),
            (.teal, 0x01635E, 0x01534F, 0x91E2DC),
            (.cyan, 0x015D81, 0x014E6D, 0x9CDAFE),
            (.indigo, 0x4648A0, 0x3C3F81, 0xC6CDFF),
            (.purple, 0x6F388C, 0x5C3372, 0xE3C2F7),
            (.pink, 0x8E2A55, 0x742947, 0xFDBCD1),
            (.gray, 0x555555, 0x484848, 0xD1D1D1),
        ]
        for (choice, light, dark, ring) in table {
            assertAccent(VitaAccent(rawValue: choice.rawValue, customHex: ""), light, dark, ring, choice.rawValue)
        }
    }

    func testCustomColorsMatchTheTable() {
        assertAccent(VitaAccent(rawValue: "custom", customHex: "#007AFF"), 0x1853A1, 0x1C4782, 0xB5D3FF, "Blau")
        assertAccent(VitaAccent(rawValue: "custom", customHex: "#FFD60A"), 0x714E02, 0x604101, 0xEECB95, "Gelb")
        for colorless in ["#FFFFFF", "#000000"] {
            assertAccent(VitaAccent(rawValue: "custom", customHex: colorless), 0x555555, 0x484848, 0xD1D1D1, colorless)
        }
    }

    /// Petrol hat feste Werte; die Formel ergäbe etwas anderes.
    func testStandardIsFixedPetrol() {
        for accent in [
            VitaAccent.standard,
            VitaAccent(profile: nil),
            VitaAccent(rawValue: "blue", customHex: "#FF0000"),
            VitaAccent(rawValue: "unbekannt", customHex: "#FF0000"),
            VitaAccent(rawValue: "custom", customHex: "kaputt"),
        ] {
            XCTAssertTrue(accent.isStandard)
            assertAccent(accent, 0x0B4F54, 0x0F4448, 0xFFA58A, "Standard")
        }
        XCTAssertFalse(VitaAccent(rawValue: "custom", customHex: "#007AFF").isStandard, "eigenes Blau ist nicht der Standard")
    }

    // MARK: Lesbarkeit

    /// Über den ganzen Farbkreis: Weiß, Ring und Links bleiben lesbar.
    func testEveryHueStaysReadable() {
        for hue in stride(from: 0.0, to: 360, by: 9) {
            for chroma in [0.02, 0.08, 0.16, 0.30] {
                let chosen = VitaOklch(lightness: 0.65, chroma: chroma, hue: hue).hex
                let palette = VitaOklch.accent(chosen)
                for card in [palette.light, palette.dark] {
                    XCTAssertGreaterThanOrEqual(VitaOklch.contrast(0xFFFFFF, card), 6.8, "\(hue)")
                    XCTAssertGreaterThanOrEqual(VitaOklch.contrast(palette.ring, card), 4.5, "\(hue)")
                }
            }
        }
    }

    func testLinksAreReadableOnCardPageAndHeader() {
        let accents = AppAccentColor.allCases.map { VitaAccent(rawValue: $0.rawValue, customHex: "#FFD60A") }
        for accent in accents {
            for style in [UIUserInterfaceStyle.light, .dark] {
                for background in [VitaPalette.card, VitaPalette.background] {
                    XCTAssertGreaterThanOrEqual(VitaOklch.contrast(hex(accent.link, style), hex(background, style)), 4.5)
                }
                for tone in VitaTone.allCases {
                    XCTAssertGreaterThanOrEqual(
                        VitaOklch.contrast(hex(accent.link(on: tone), style), hex(tone.header, style)), 4.4, "\(tone)"
                    )
                }
                XCTAssertGreaterThanOrEqual(VitaOklch.contrast(hex(accent.buttonText, style), hex(accent.button, style)), 4.5)
                XCTAssertGreaterThanOrEqual(VitaOklch.contrast(hex(accent.textButton, style), hex(accent.card, style)), 4.5)
            }
        }
    }

    func testTonesAreReadable() {
        for tone in VitaTone.allCases {
            for style in [UIUserInterfaceStyle.light, .dark] {
                XCTAssertGreaterThanOrEqual(VitaOklch.contrast(hex(tone.text, style), hex(VitaPalette.card, style)), 4.5, "\(tone)")
                XCTAssertGreaterThanOrEqual(VitaOklch.contrast(hex(tone.text, style), hex(tone.field, style)), 4.5, "\(tone)")
                XCTAssertGreaterThanOrEqual(VitaOklch.contrast(0xFFFFFF, hex(tone.solid, style)), 3, "\(tone)")
            }
        }
        for style in [UIUserInterfaceStyle.light, .dark] {
            XCTAssertGreaterThanOrEqual(VitaOklch.contrast(hex(VitaPalette.quietText, style), hex(VitaPalette.background, style)), 4.5)
        }
    }

    /// Farbkreise der Auswahl: hell trägt die Füllung, dunkel notfalls die Kontur.
    func testColorDotsStandOutOnTheCard() {
        let fills = HabitColor.allCases.map(\.color.vitaSymbolFill) + [VitaTone.tasks.solid]
        for fill in fills {
            XCTAssertGreaterThanOrEqual(VitaOklch.contrast(hex(fill, .light), hex(VitaPalette.card, .light)), 3)
        }
        XCTAssertGreaterThanOrEqual(VitaOklch.contrast(hex(VitaPalette.quietText, .dark), hex(VitaPalette.card, .dark)), 4.5)
    }

    // MARK: Personen

    func testPersonColorsAreFixed() {
        let me = UUID(), anna = UUID(), ben = UUID()
        XCTAssertEqual(VitaPersonColor.tone(for: me, me: me, members: [me, anna]), .petrol)
        XCTAssertEqual(VitaPersonColor.tone(for: anna, me: me, members: [me, anna]), .berry)
        XCTAssertNil(VitaPersonColor.tone(for: nil, me: me, members: [me, anna]), "ehemaliges Mitglied")
        // Unabhängig von der Reihenfolge und nie zweimal dieselbe.
        let first = [anna, ben].map { VitaPersonColor.tone(for: $0, me: me, members: [me, anna, ben]) }
        let second = [anna, ben].map { VitaPersonColor.tone(for: $0, me: me, members: [ben, me, anna]) }
        XCTAssertEqual(first, second)
        XCTAssertNotEqual(first[0], first[1])
    }

    // MARK: Tauziehen und Balken

    func testTugOfWarMovesToTheLeader() {
        func position(_ mine: Int, _ theirs: Int) -> Double { VitaTugOfWar.position(mine: mine, theirs: theirs) }
        XCTAssertEqual(position(5, 5), 0)
        XCTAssertEqual(position(6, 5), -0.34, accuracy: 0.001)
        XCTAssertEqual(position(5, 6), 0.34, accuracy: 0.001)
        XCTAssertEqual(position(20, 5), -1, accuracy: 0.001)
        XCTAssertEqual(position(0, 500), 1, accuracy: 0.001)
        XCTAssertEqual(VitaTugOfWar.spoken(mine: 5, theirs: 5, otherName: "Anna"), "Gleichstand")
        XCTAssertEqual(VitaTugOfWar.spoken(mine: 6, theirs: 5, otherName: "Anna"), "Du liegst mit 1 Punkt vorn")
        XCTAssertEqual(VitaTugOfWar.spoken(mine: 2, theirs: 5, otherName: "Anna"), "Anna liegt mit 3 Punkten vorn")
    }

    func testSegmentBarBecomesOneBarWhenThereAreMany() {
        XCTAssertEqual(VitaSegmentBar.layout(segments: 10, filled: 3).count, 10)
        XCTAssertEqual(VitaSegmentBar.layout(segments: 0, filled: 0).count, 1)
        let many = VitaSegmentBar.layout(segments: 20, filled: 5)
        XCTAssertEqual(many.count, 1)
        XCTAssertEqual(many.filled, 0.25)
    }
}
