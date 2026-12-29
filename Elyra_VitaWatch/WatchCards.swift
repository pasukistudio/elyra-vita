import SwiftUI
import UIKit

// Karten, Symbolfelder und Knöpfe wie auf dem iPhone (`VitaCards.swift`), in
// Größen für die Uhr. Farben kommen aus `VitaTone` und `VitaPalette`.

// MARK: - Kopfkarte

/// Die eine getönte Kopfkarte einer Seite: was hier zählt, auf einen Blick.
struct WatchHeaderCard<Content: View>: View {
    /// Ohne Ton eine ruhige Karte: auf Seiten, deren Knöpfe schon farbig sind.
    var tone: VitaTone?
    var verticalPadding: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, verticalPadding)
            .background(tone?.header ?? VitaPalette.card, in: RoundedRectangle(cornerRadius: WatchDesign.cardRadius))
    }
}

extension View {
    /// Kopfkarte als Zeile einer Liste: Sie bringt Fläche und Rand selbst mit.
    func watchHeaderRow() -> some View {
        listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
    }
}

/// Überschrift und Fortschritt in Abschnitten, für Gewohnheiten und Einkauf.
struct WatchProgressHeader: View {
    let title: String
    let done: Int
    let total: Int
    let tone: VitaTone

    var body: some View {
        WatchHeaderCard(tone: tone) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.title3.bold())
                    .minimumScaleFactor(0.7)
                    .lineLimit(2)
                    .contentTransition(.numericText(value: Double(done)))
                WatchSegmentBar(segments: total, filled: Double(done), tone: .done, track: VitaPalette.card)
            }
        }
        .animation(.smooth, value: done)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Symbolfeld

/// Symbol auf zartem Feld, wie `VitaSymbolField` auf dem iPhone.
struct WatchSymbolField: View {
    let systemImage: String
    private let symbolColor: Color
    private let fieldColor: Color
    @ScaledMetric private var size: CGFloat

    init(systemImage: String, tone: VitaTone, size: CGFloat = 34) {
        self.systemImage = systemImage
        symbolColor = tone.text
        fieldColor = tone.field
        _size = ScaledMetric(wrappedValue: size, relativeTo: .headline)
    }

    /// Für frei gewählte Farben, z. B. die einer Gewohnheit.
    init(systemImage: String, color: Color, size: CGFloat = 34) {
        self.systemImage = systemImage
        symbolColor = Color(uiColor: VitaContrast.readable(UIColor(color), on: UIColor(VitaPalette.card)))
        fieldColor = color.opacity(0.2)
        _size = ScaledMetric(wrappedValue: size, relativeTo: .headline)
    }

    var body: some View {
        let side = min(size, 44)
        Image(systemName: systemImage)
            .resizable()
            .scaledToFit()
            .fontWeight(.semibold)
            .padding(side * 0.25)
            .frame(width: side, height: side)
            .foregroundStyle(symbolColor)
            .background(fieldColor, in: RoundedRectangle(cornerRadius: side * 0.29))
            .accessibilityHidden(true)
    }
}

// MARK: - Fortschritt

/// Fortschritt in Abschnitten, wie `VitaSegmentBar` auf dem iPhone, aber im hellen
/// Wert des Tons: Der Balken ist klein und muss im Vorbeischauen zu erkennen sein.
struct WatchSegmentBar: View {
    let segments: Int
    /// Gefüllte Abschnitte, auch Bruchteile.
    let filled: Double
    let tone: VitaTone
    /// Leere Abschnitte; ohne Angabe das zarte Feld des Tons.
    var track: Color?

    /// Auf der schmalen Uhr sind mehr als zwölf Teile nur noch Krümel: dann ein
    /// durchgehender Balken.
    private var layout: (count: Int, filled: Double) {
        guard segments > 12 else { return (max(1, segments), filled) }
        return (1, filled / Double(segments))
    }

    var body: some View {
        let layout = layout
        HStack(spacing: 3) {
            ForEach(0 ..< layout.count, id: \.self) { index in
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(track ?? tone.field)
                        Rectangle()
                            .fill(tone.text)
                            .frame(width: geometry.size.width * min(1, max(0, layout.filled - Double(index))))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 3.5))
            }
        }
        .frame(height: 8)
        .animation(.smooth, value: filled)
        .accessibilityHidden(true)
    }
}

// MARK: - Knöpfe

/// Die drei Knöpfe der Uhr. Je Seite gibt es höchstens einen Hauptknopf.
struct WatchButtonStyle: ButtonStyle {
    enum Kind {
        /// Volle Fläche im Ton des Bereichs: „Speichern“, „Abhaken“.
        case main(VitaTone)
        /// Zart getönt, z. B. die Wassermengen.
        case tone(VitaTone)
        /// Zurück, Zurücknehmen, Rückgängig.
        case quiet
    }

    let kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        WatchButtonBody(kind: kind, configuration: configuration)
    }
}

/// Eigene Ansicht, weil ein `ButtonStyle` die Umgebung nicht zuverlässig liest.
private struct WatchButtonBody: View {
    let kind: WatchButtonStyle.Kind
    let configuration: ButtonStyle.Configuration
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.headline)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(foreground)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(background, in: RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.5)
    }

    private var foreground: Color {
        switch kind {
        case .main: VitaPalette.background
        case .tone(let tone): tone.text
        case .quiet: .primary
        }
    }

    private var background: Color {
        switch kind {
        case .main(let tone): tone.text
        case .tone(let tone): tone.field
        case .quiet: WatchDesign.quietButton
        }
    }
}

extension ButtonStyle where Self == WatchButtonStyle {
    static func watch(_ kind: WatchButtonStyle.Kind) -> WatchButtonStyle {
        WatchButtonStyle(kind: kind)
    }
}

// MARK: - Hinweise

/// Leerer oder noch nicht geladener Bereich: ein kurzer Satz mit Symbol.
struct WatchHintCard: View {
    let title: String
    var message: String?
    var systemImage = "iphone"
    let tone: VitaTone

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            WatchSymbolField(systemImage: systemImage, tone: tone)
            Text(title)
                .font(.headline)
            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(VitaPalette.quietText)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
        .watchCard()
    }

    static func notLoaded(tone: VitaTone) -> WatchHintCard {
        WatchHintCard(title: "Noch nicht geladen", message: "Öffne Elyra Vita einmal auf dem iPhone.", tone: tone)
    }
}

/// Überfällig wie auf dem iPhone: Uhr-Symbol und Amber, nicht nur Farbe.
struct WatchOverdueText: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Image(systemName: "clock.fill").imageScale(.small)
            Text(text)
        }
        .fontWeight(.semibold)
        .foregroundStyle(VitaTone.amber.text)
    }
}
