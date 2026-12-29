import PasukiUI
import SwiftUI

// MARK: - VitaAccent

/// Die gewählte Akzentfarbe mit allem, was sie färbt: Essen-Karte, Links,
/// gewählter Tab, Hauptknöpfe und die Meldungsleiste. Bereichstöne (`VitaTone`)
/// und Personenfarben (`VitaPersonColor`) bleiben davon unberührt.
///
/// Der Standard ist Petrol mit festen Werten; jede andere Farbe läuft durch die
/// Regel in `VitaOklch`, damit weiße Schrift auf der Karte immer lesbar ist.
struct VitaAccent: Equatable {
    /// Gewählter Farbwert; nil beim Standard.
    private let hex: UInt32?
    private let isPink: Bool
    private let cardLight: UInt32
    private let cardDark: UInt32
    private let ringHex: UInt32

    static let standard = VitaAccent(hex: nil, isPink: false)

    /// Aus dem Profil. „blue“ ist der Platz für Petrol (Standard); auch
    /// unbekannte Werte und eine unlesbare eigene Farbe fallen darauf zurück.
    init(rawValue: String, customHex: String) {
        let choice = AppAccentColor(rawValue: rawValue)
        if choice == .custom {
            self.init(hex: Self.parse(customHex), isPink: false)
        } else {
            let preset = choice == .blue ? nil : choice.preset
            self.init(hex: preset.flatMap { Self.parse($0.hex) }, isPink: choice == .pink)
        }
    }

    init(profile: UserSettings?) {
        self.init(rawValue: profile?.accentColorRawValue ?? AppAccentColor.blue.rawValue,
                  customHex: profile?.customAccentHex ?? "")
    }

    private init(hex: UInt32?, isPink: Bool) {
        self.hex = hex
        self.isPink = isPink
        let palette = hex.map { VitaOklch.accent($0, isPink: isPink) }
            ?? .init(light: 0x0B4F54, dark: 0x0F4448, ring: 0xFFA58A)
        cardLight = palette.light
        cardDark = palette.dark
        ringHex = palette.ring
    }

    static func parse(_ text: String) -> UInt32? {
        let digits = text.replacingOccurrences(of: "#", with: "")
        guard digits.count == 6 else { return nil }
        return UInt32(digits, radix: 16)
    }

    var isStandard: Bool { hex == nil }

    // MARK: Farben

    /// Der gewählte Farbton (Rosa ohne den Stich ins Rote): für Flächen mit `vitaOnColor`.
    var base: Color {
        if isPink { return Color(light: VitaOklch.pink, dark: VitaOklch.pink) }
        return hex.map { Color(light: $0, dark: $0) } ?? VitaBrand.color
    }

    /// Tiefe Fläche unter weißer Schrift: Essen-Karte, Meldungsleiste.
    var card: Color { Color(light: cardLight, dark: cardDark) }

    /// Ring und Balken auf der tiefen Karte.
    var ring: Color { Color(light: ringHex, dark: ringHex) }

    /// Nebentext auf der tiefen Karte.
    var secondaryText: Color { .white.opacity(isStandard ? 0.78 : 0.80) }

    /// Feld einer eingetragenen Mahlzeit und das Symbol darin.
    var mealField: Color { isStandard ? Color(light: 0xD5583B, dark: 0xD5583B) : ring }
    var mealSymbol: Color { isStandard ? .white : card }

    /// Textknopf auf der tiefen Karte, zum Beispiel „Rückgängig“.
    var textButton: Color { isStandard ? Color(light: 0xA6E3E3, dark: 0xA6E3E3) : ring }

    /// Hauptknopf auf heller oder farbiger Fläche, im Dunkeln hell mit dunkler Schrift.
    var button: Color { Color(light: cardLight, dark: isStandard ? 0x7FD3D4 : ringHex) }
    var buttonText: Color { Color(light: 0xFFFFFF, dark: 0x0C1415) }

    /// Links und Symbole auf Karte und Seitengrund; zugleich `tint` der App.
    var link: Color { link(onLight: [], onDark: []) }

    /// Links auf einer getönten Kopfkarte.
    func link(on tone: VitaTone) -> Color {
        link(onLight: [tone.headerHex.light], onDark: [tone.headerHex.dark])
    }

    private func link(onLight: [UInt32], onDark: [UInt32]) -> Color {
        guard let hex else { return VitaTone.petrol.text }
        // 3A4340 ist die Auswahlfläche der Tab-Leiste im Dunkeln.
        let link = VitaOklch.link(
            hex, isPink: isPink,
            onLight: [VitaPalette.cardHex.light, VitaPalette.backgroundHex.light] + onLight,
            onDark: [VitaPalette.cardHex.dark, VitaPalette.backgroundHex.dark, 0x3A4340] + onDark
        )
        return Color(light: link.light, dark: link.dark)
    }
}

extension EnvironmentValues {
    /// Akzentfarbe des Profils mit Karte, Ring, Knopf und Link.
    @Entry var vitaAccent = VitaAccent.standard
}

extension View {
    /// Akzentfarbe und Hell/Dunkel des Profils. Blätter erben beides nicht
    /// zuverlässig und bekommen es deshalb einzeln.
    func vitaAppearance(_ accent: VitaAccent, colorScheme: ColorScheme?) -> some View {
        tint(accent.link)
            .environment(\.vitaAccent, accent)
            .environment(\.elyraAccentColor, accent.base)
            .preferredColorScheme(colorScheme)
    }
}

// MARK: - Bausteine der Essen-Karte

/// Ring auf der tiefen Karte, Bahn 16 % Weiß.
struct VitaAccentRing: View {
    let progress: Double
    var lineWidth: CGFloat = 12
    @Environment(\.vitaAccent) private var accent

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.16), lineWidth: lineWidth)
            if progress > 0 {
                Circle()
                    .trim(from: 0, to: min(1, progress))
                    .stroke(accent.ring, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .padding(lineWidth / 2)
        .animation(.smooth, value: progress)
        .accessibilityHidden(true)
    }
}

/// Symbol einer Mahlzeit auf der tiefen Karte, mit Plus zum Eintragen.
struct VitaMealField: View {
    let systemImage: String
    let isLogged: Bool
    var side: CGFloat = 54
    @Environment(\.vitaAccent) private var accent

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: side * 0.39, weight: .semibold))
            .foregroundStyle(isLogged ? accent.mealSymbol : .white)
            .frame(width: side, height: side)
            .background(
                isLogged ? accent.mealField : .white.opacity(0.13),
                in: RoundedRectangle(cornerRadius: side * 0.31, style: .continuous)
            )
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "plus")
                    .font(.system(size: side * 0.2, weight: .heavy))
                    .foregroundStyle(accent.card)
                    .frame(width: side * 0.37, height: side * 0.37)
                    .background(.white, in: Circle())
                    .overlay { Circle().stroke(accent.card, lineWidth: 2) }
                    .offset(x: 5, y: 5)
            }
            .accessibilityHidden(true)
    }
}

/// Kleine Essen-Karte mit Beispielwerten für die Farbauswahl, in den Farben der echten.
struct VitaAccentPreview: View {
    @Environment(\.vitaAccent) private var accent

    var body: some View {
        HStack(spacing: VitaSpacing.medium) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Essen").font(.subheadline.weight(.semibold))
                Text("1.580").font(.title.bold())
                Text("Kalorien übrig")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(accent.secondaryText)
            }
            Spacer(minLength: 0)
            HStack(spacing: 14) {
                VitaMealField(systemImage: "cup.and.saucer.fill", isLogged: true, side: 42)
                VitaMealField(systemImage: "fork.knife", isLogged: false, side: 42)
            }
            VitaAccentRing(progress: 0.35, lineWidth: 8).frame(width: 58, height: 58)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .foregroundStyle(.white)
        .vitaCard(background: accent.card)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityHidden(true)
    }
}

#Preview("Akzentfarben") {
    ScrollView {
        ForEach(PasukiColorPreset.allCases) { preset in
            VitaAccentPreview()
                .environment(\.vitaAccent, VitaAccent(rawValue: preset.rawValue, customHex: ""))
        }
        .padding()
    }
}
