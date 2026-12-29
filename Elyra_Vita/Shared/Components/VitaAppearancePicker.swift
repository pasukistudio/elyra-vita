import SwiftUI

// Auswahl von Symbol und Farbe, gemeinsam für Gewohnheiten und Aufgaben.

/// Spalten eines Auswahlrasters.
private func pickerColumns(_ count: Int) -> [GridItem] {
    Array(repeating: GridItem(.flexible(), spacing: VitaSpacing.xxSmall), count: count)
}

// MARK: - VitaSymbolPicker

/// Raster der Symbole; seltenere erst nach „Mehr Symbole“.
struct VitaSymbolPicker: View {
    typealias Item = (name: String, title: String)

    /// Gewählter SF-Symbol-Name; leer heißt automatisch.
    @Binding var selection: String
    let common: [Item]
    let all: [Item]
    /// Farbe der Vorschau, ohne Wahl der Ton des Bereichs.
    let color: Color?
    let tone: VitaTone
    let moreIdentifier: String
    @State private var showsAll: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        selection: Binding<String>, common: [Item], all: [Item], color: Color?, tone: VitaTone, moreIdentifier: String
    ) {
        _selection = selection
        self.common = common
        self.all = all
        self.color = color
        self.tone = tone
        self.moreIdentifier = moreIdentifier
        // Ein gewähltes seltenes Symbol gleich zeigen.
        let name = selection.wrappedValue
        _showsAll = State(initialValue: all.contains { $0.name == name } && !common.contains { $0.name == name })
    }

    var body: some View {
        // Weniger Spalten bei sehr großer Schrift, damit jede Fläche 44 Punkte breit bleibt.
        LazyVGrid(columns: pickerColumns(dynamicTypeSize.isAccessibilitySize ? 4 : 6), spacing: 10) {
            ForEach(showsAll ? all : common, id: \.name) { item in
                let selected = selection == item.name
                Button { selection = item.name } label: {
                    VitaSymbolField(systemImage: item.name, color: color, tone: tone)
                        .overlay {
                            if selected {
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .strokeBorder(color?.vitaReadable ?? tone.text, lineWidth: 2.5)
                                    .padding(-3)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        // Symbole wachsen nur mäßig mit, sonst passen keine Spalten mehr.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.vertical, VitaSpacing.xSmall)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Symbol")
        .sensoryFeedback(.selection, trigger: selection)
        if !showsAll {
            Button("Mehr Symbole") { withAnimation(.snappy) { showsAll = true } }
                .accessibilityIdentifier(moreIdentifier)
        }
    }
}

// MARK: - VitaColorPicker

/// Die 16 Farben in zwei vollen Reihen.
struct VitaColorPicker: View {
    /// Markierte Farbe; nil, solange keine gewählt ist.
    let selected: HabitColor?
    let onSelect: (HabitColor) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        LazyVGrid(columns: pickerColumns(dynamicTypeSize.isAccessibilitySize ? 4 : 8), spacing: VitaSpacing.xxSmall) {
            ForEach(HabitColor.allCases) { item in
                let isSelected = selected == item
                Button { onSelect(item) } label: {
                    VitaColorDot(color: item.color.vitaSymbolFill)
                        .overlay {
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.caption.bold())
                                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .sensoryFeedback(.selection, trigger: isSelected)
            }
        }
        .padding(.vertical, VitaSpacing.xxSmall)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Farbe")
    }
}

// MARK: - VitaColorDot

/// Farbkreis der Auswahl. Dunkel mit feiner Kontur, sonst gehen dunkle Farben
/// wie Marineblau auf der Karte unter.
struct VitaColorDot: View {
    let color: Color
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Circle()
            .fill(color)
            .overlay {
                if colorScheme == .dark { Circle().strokeBorder(VitaPalette.quietText, lineWidth: 1) }
            }
            .frame(width: 30, height: 30)
    }
}

// MARK: - VitaAutomaticRow

/// „Automatisch“ als erste Wahl über einem der Raster, mit Haken, solange sie
/// gilt. Bei sehr großer Schrift gehört die Breite dem Text: ohne Symbol.
struct VitaAutomaticRow<Icon: View>: View {
    /// Was automatisch heißt, z. B. „Passend zum Namen“.
    let detail: String
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder var icon: Icon
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: VitaSpacing.medium) {
                if !dynamicTypeSize.isAccessibilitySize { icon.frame(minWidth: 44) }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Automatisch").foregroundStyle(Color.primary)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(VitaPalette.quietText)
                }
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(.tint)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Automatisch, \(detail)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
