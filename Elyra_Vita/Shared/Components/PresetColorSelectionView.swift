import PasukiUI
import SwiftUI

// MARK: - PresetColorSelectionView

/// Wählt eine Elyra-Vita-Presetfarbe oder einen eigenen Farbwert aus.
/// Farbfelder mit Auswahlzeichen; das Häkchen ist auf jeder Farbe lesbar
/// (`vitaOnColor`), ein Ring macht die Auswahl auch ohne Farbe erkennbar.
struct PresetColorSelectionView: View {
    // MARK: - Eingaben und Aktionen

    /// Der aktuell gespeicherte Hex-Wert der Auswahl.
    @Binding var selection: String

    /// Wird ausgeführt, wenn ein festes Preset ausgewählt wurde.
    var onPresetSelected: ((PasukiColorPreset) -> Void)?

    /// Wird ausgeführt, wenn der Benutzer eine eigene Farbe wählt.
    var onCustomColorChanged: ((String) -> Void)?

    /// Optionaler gemeinsamer Pro-Zugriff. Ohne Service bleibt die bisherige
    /// freie Auswahl aktiv, bis die App ihren StoreKit-Service einspeist.
    var proAccess: (any PasukiProAccess)?

    @ScaledMetric(relativeTo: .body) private var swatchSize: CGFloat = 34

    // MARK: - Abgeleitete Werte

    /// Die aus dem Hex-Wert erzeugte SwiftUI-Farbe.
    private var selectedColor: Color {
        Color(hexString: selection)
    }

    /// Feldgröße: wächst mit der Schrift, höchstens auf 52 pt.
    private var side: CGFloat { min(swatchSize, 52) }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: max(side, 44) + 4), spacing: VitaSpacing.small)]
    }

    /// Gewähltes Preset, falls die Auswahl keines ist: eigene Farbe.
    private var selectedPreset: PasukiColorPreset? {
        PasukiColorPreset.allCases.first { selection.caseInsensitiveCompare($0.hex) == .orderedSame }
    }

    /// Binding für den nativen ColorPicker.
    /// Der ColorPicker arbeitet mit Color, gespeichert wird aber weiterhin Hex.
    private var customColorBinding: Binding<Color> {
        Binding(
            get: { selectedColor },
            set: { newColor in
                if let hex = newColor.toHex() {
                    selection = hex
                    onCustomColorChanged?(hex)
                }
            }
        )
    }

    // MARK: - Ansicht

    var body: some View {
        VStack(alignment: .leading, spacing: VitaSpacing.medium) {
            LabeledContent("Akzentfarbe") {
                Text(selectedTitle)
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: VitaSpacing.small) {
                ForEach(PasukiColorPreset.allCases) { preset in
                    presetButton(preset)
                }
            }
            Divider()
            ColorPicker(
                selection: customColorBinding,
                supportsOpacity: false
            ) {
                HStack(spacing: VitaSpacing.small) {
                    Label("Eigene Farbe", systemImage: "paintpalette")
                    if !customColorIsAvailable {
                        Image(systemName: "lock.fill")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Pro")
                    }
                    if selectedPreset == nil {
                        Image(systemName: "checkmark")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(.tint)
                            .accessibilityLabel("Ausgewählt")
                    }
                }
            }
            .disabled(!customColorIsAvailable)
            .accessibilityIdentifier("settings.accent.custom")
        }
        .padding(.vertical, VitaSpacing.xSmall)
        .sensoryFeedback(.selection, trigger: selection)
    }

    private var selectedTitle: String {
        guard let selectedPreset else { return "Eigene Farbe" }
        return selectedPreset == .blue ? "Petrol (Standard)" : String(localized: selectedPreset.title)
    }

    // MARK: - Einzelnes Preset

    private var customColorIsAvailable: Bool {
        guard let proAccess else { return true }
        return PasukiAccentColorSelection.custom(hex: selection)
            .isAvailable(for: proAccess)
    }

    /// „Blau“ ist die Voreinstellung jedes Profils und steht für die Hausfarbe.
    private func displayColor(for preset: PasukiColorPreset) -> Color {
        preset == .blue ? VitaBrand.color : preset.color
    }

    private func presetButton(_ preset: PasukiColorPreset) -> some View {
        let isSelected = selectedPreset == preset
        let color = displayColor(for: preset)

        return Button {
            withAnimation(.snappy(duration: 0.2)) {
                selection = preset.hex
                onPresetSelected?(preset)
            }
        } label: {
            ZStack {
                Circle()
                    .fill(color.gradient)
                    .frame(width: side, height: side)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(color.vitaOnColor)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(3)
            .overlay {
                Circle()
                    .strokeBorder(isSelected ? color : .clear, lineWidth: 2)
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preset == .blue ? Text("Petrol (Standard)") : Text(preset.title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("settings.accent.\(preset.rawValue)")
    }
}

#Preview {
    @Previewable @State var hex = PasukiColorPreset.orange.hex
    List {
        PresetColorSelectionView(selection: $hex)
    }
}
