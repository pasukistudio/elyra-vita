import SwiftUI

// MARK: - VitaHeaderCard

/// Die eine getönte Kopfkarte einer Seite, als eigene Gruppe in einer `List`.
/// Außerhalb einer Liste: `.vitaCard(background: tone.header)`.
struct VitaHeaderCard<Content: View>: View {
    let tone: VitaTone
    @ViewBuilder var content: Content

    var body: some View {
        Section {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .listRowInsets(EdgeInsets(top: 18, leading: 18, bottom: 18, trailing: 18))
                .listRowBackground(tone.header)
        }
    }
}

// MARK: - VitaSymbolField

/// Symbol auf zartem Feld. In Kacheln zeigt eine Marke unten rechts, ob etwas
/// offen oder erledigt ist; das Feld selbst bleibt dabei gleich zart.
struct VitaSymbolField: View {
    enum Mark {
        case open, done
    }

    let systemImage: String
    let symbolColor: Color
    let fieldColor: Color
    var mark: Mark?
    var size: CGFloat = 44
    @ScaledMetric(relativeTo: .body) private var scale = 1.0

    init(systemImage: String, tone: VitaTone, mark: Mark? = nil, size: CGFloat = 44) {
        self.systemImage = systemImage
        symbolColor = tone.text
        fieldColor = tone.field
        self.mark = mark
        self.size = size
    }

    /// Für frei gewählte Farben, z. B. die einer Gewohnheit.
    init(systemImage: String, color: Color, mark: Mark? = nil, size: CGFloat = 44) {
        self.systemImage = systemImage
        symbolColor = color.vitaReadable
        fieldColor = color.opacity(0.16)
        self.mark = mark
        self.size = size
    }

    /// Frei gewählte Farbe, ohne Wahl der Ton des Bereichs.
    init(systemImage: String, color: Color?, tone: VitaTone, mark: Mark? = nil, size: CGFloat = 44) {
        if let color {
            self.init(systemImage: systemImage, color: color, mark: mark, size: size)
        } else {
            self.init(systemImage: systemImage, tone: tone, mark: mark, size: size)
        }
    }

    var body: some View {
        let side = size * min(scale, 1.5)
        Image(systemName: systemImage)
            .font(.system(size: side * 0.45, weight: .semibold))
            .foregroundStyle(symbolColor)
            .frame(width: side, height: side)
            .background(fieldColor, in: RoundedRectangle(cornerRadius: side * 0.29, style: .continuous))
            .overlay(alignment: .bottomTrailing) { markView(side: side * 0.4).offset(x: 5, y: 5) }
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func markView(side: CGFloat) -> some View {
        switch mark {
        case .done:
            Image(systemName: "checkmark")
                .font(.system(size: side * 0.5, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: side, height: side)
                .background(VitaTone.done.solid, in: Circle())
                .overlay { Circle().stroke(VitaPalette.card, lineWidth: 2) }
                .transition(.scale.combined(with: .opacity))
        case .open:
            Circle()
                .fill(VitaPalette.card)
                .overlay { Circle().strokeBorder(VitaPalette.quietText, lineWidth: 1.5) }
                .frame(width: side, height: side)
                .overlay { Circle().stroke(VitaPalette.card, lineWidth: 2).padding(-1) }
        case nil:
            EmptyView()
        }
    }
}

// MARK: - VitaSegmentBar

/// Fortschritt in Abschnitten, damit man ihn auch ohne Farbe zählen kann.
struct VitaSegmentBar: View {
    let segments: Int
    /// Gefüllte Abschnitte, auch Bruchteile.
    let filled: Double
    let tone: VitaTone
    /// Leere Abschnitte; ohne Angabe das zarte Feld des Tons.
    var track: Color?

    /// Ab 16 Teilen wären die Abschnitte nur noch Krümel: dann ein durchgehender Balken.
    static func layout(segments: Int, filled: Double) -> (count: Int, filled: Double) {
        guard segments > 15 else { return (max(1, segments), filled) }
        return (1, filled / Double(segments))
    }

    var body: some View {
        let layout = Self.layout(segments: segments, filled: filled)
        HStack(spacing: 4) {
            ForEach(0 ..< layout.count, id: \.self) { index in
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(track ?? tone.field)
                        Rectangle()
                            .fill(tone.solid)
                            .frame(width: geometry.size.width * min(1, max(0, layout.filled - Double(index))))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        }
        .frame(height: 10)
        .animation(.smooth, value: filled)
        .accessibilityHidden(true)
    }
}

// MARK: - VitaToneButtonStyle

/// Zart getönter Knopf in einem Bereichston, 44 pt hoch.
struct VitaToneButtonStyle: ButtonStyle {
    let tone: VitaTone
    /// Füllt die Breite, z. B. drei Mengen nebeneinander.
    var isWide = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(tone.text)
            // In voller Breite zählt der Platz für den Text, nicht der Rand.
            .padding(.horizontal, isWide ? 6 : 14)
            .frame(maxWidth: isWide ? .infinity : nil, minHeight: 44)
            .background(tone.field, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}

extension ButtonStyle where Self == VitaToneButtonStyle {
    static func vitaTone(_ tone: VitaTone, isWide: Bool = false) -> VitaToneButtonStyle {
        VitaToneButtonStyle(tone: tone, isWide: isWide)
    }
}

// MARK: - VitaChevron

/// Pfeil hinter einem Kartenkopf, der eine Seite öffnet.
struct VitaChevron: View {
    var color = VitaPalette.quietText

    var body: some View {
        Image(systemName: "chevron.forward")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }
}

// MARK: - VitaEmptyRow

/// Leerer Bereich in einer Karte oder Listenzeile: ein kurzer Satz und ein
/// Knopf, der ihn füllt. Für ganze Seiten gibt es `VitaEmptyState`.
struct VitaEmptyRow: View {
    let message: String
    let actionTitle: String
    let tone: VitaTone
    /// Vorgelesener Name, wenn der Knopf allein zu wenig sagt.
    var actionLabel: String?
    let action: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: VitaSpacing.medium) {
                text.fixedSize()
                Spacer(minLength: VitaSpacing.small)
                button.fixedSize()
            }
            VStack(alignment: .leading, spacing: 10) {
                text.fixedSize(horizontal: false, vertical: true)
                button
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var text: some View {
        Text(message).font(.subheadline).foregroundStyle(VitaPalette.quietText)
    }

    private var button: some View {
        Button(actionTitle, action: action)
            .buttonStyle(.vitaTone(tone))
            .accessibilityLabel(actionLabel ?? actionTitle)
    }
}

#Preview("Karten") {
    List {
        VitaHeaderCard(tone: .habits) {
            Text("3 von 6 geschafft").font(.title3.bold())
        }
        Section {
            HStack(spacing: 16) {
                VitaSymbolField(systemImage: "figure.walk", tone: .green, mark: .open)
                VitaSymbolField(systemImage: "book.fill", color: .purple, mark: .done)
                VitaSegmentBar(segments: 10, filled: 3, tone: .water)
            }
            VitaEmptyRow(message: "Noch kein Gewicht", actionTitle: "Eintragen", tone: .weight) {}
        }
    }
    .vitaList()
}
