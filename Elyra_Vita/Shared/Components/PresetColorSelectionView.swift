import PasukiUI
import SwiftUI

// MARK: - PresetColorSelectionView

/// Wählt eine Voreinstellung oder einen eigenen Farbwert als Akzentfarbe.
/// Oben zeigt eine kleine Essen-Karte, wie die Farbe in der App wirkt: Sie ist
/// deutlich tiefer als die Farbkreise. Häkchen und Name folgen der gespeicherten
/// Auswahl, nicht dem Farbwert; ein eigenes Blau ist sonst nicht von der
/// Voreinstellung zu unterscheiden.
struct PresetColorSelectionView: View {
    // MARK: - Eingaben und Aktionen

    /// Die gespeicherte Auswahl.
    let selection: AppAccentColor

    /// Der gespeicherte eigene Farbwert, auch wenn gerade eine Voreinstellung gilt.
    let customHex: String

    /// Wird ausgeführt, wenn eine Voreinstellung ausgewählt wurde.
    var onPresetSelected: (PasukiColorPreset) -> Void = { _ in }

    /// Wird ausgeführt, wenn der Benutzer eine eigene Farbe wählt.
    var onCustomColorSelected: (String) -> Void = { _ in }

    /// Optionaler gemeinsamer Pro-Zugriff. Ohne Service bleibt die bisherige
    /// freie Auswahl aktiv, bis die App ihren StoreKit-Service einspeist.
    var proAccess: (any PasukiProAccess)?

    @ScaledMetric(relativeTo: .body) private var swatchSize: CGFloat = 34

    // MARK: - Abgeleitete Werte

    private var accent: VitaAccent {
        VitaAccent(rawValue: selection.rawValue, customHex: customHex)
    }

    private var isCustom: Bool { selection == .custom }

    /// Unbekannte Werte gelten überall als Standard, also auch hier.
    private var selectedPreset: PasukiColorPreset? {
        isCustom ? nil : selection.preset ?? .blue
    }

    /// Feldgröße: wächst mit der Schrift, höchstens auf 52 pt.
    private var side: CGFloat { min(swatchSize, 52) }

    private var columns: [GridItem] {
        // Fünf Spalten, zwei gleich lange Reihen.
        Array(repeating: GridItem(.flexible(), spacing: VitaSpacing.xxSmall), count: 5)
    }

    /// Der ColorPicker arbeitet mit Color, gespeichert wird aber weiterhin Hex.
    private var customColorBinding: Binding<Color> {
        Binding(
            get: { Color(hexString: customHex) },
            set: { newColor in
                if let hex = newColor.toHex() { onCustomColorSelected(hex) }
            }
        )
    }

    // MARK: - Ansicht

    var body: some View {
        VStack(alignment: .leading, spacing: VitaSpacing.medium) {
            Text("Akzentfarbe")
            VitaAccentPreview()
                .environment(\.vitaAccent, accent)
                .animation(.snappy, value: accent)
            Text(selectedTitle)
                .font(.headline)
                .contentTransition(.opacity)
                .accessibilityLabel("Gewählt: \(selectedTitle)")
                .accessibilityIdentifier("settings.accent.name")
            LazyVGrid(columns: columns, spacing: VitaSpacing.small) {
                ForEach(Self.presets) { preset in
                    presetButton(preset)
                }
            }
            Divider()
            customRow
        }
        .padding(.vertical, VitaSpacing.xSmall)
        .sensoryFeedback(.selection, trigger: selection)
    }

    /// Petrol (Standard) zuerst, die übrigen in der gemeinsamen Reihenfolge.
    private static let presets: [PasukiColorPreset] =
        [.blue] + PasukiColorPreset.allCases.filter { $0 != .blue }

    private var selectedTitle: String {
        guard let selectedPreset else { return "Eigene Farbe" }
        return selectedPreset == .blue ? "Petrol (Standard)" : String(localized: selectedPreset.title)
    }

    // MARK: - Eigene Farbe

    private var customColorIsAvailable: Bool {
        guard let proAccess else { return true }
        return PasukiAccentColorSelection.custom(hex: customHex)
            .isAvailable(for: proAccess)
    }

    /// Ein Tipp auf die Zeile nimmt die gespeicherte eigene Farbe, der Farbkreis ändert sie.
    private var customRow: some View {
        HStack(spacing: VitaSpacing.medium) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { onCustomColorSelected(customHex) }
            } label: {
                HStack(spacing: VitaSpacing.small) {
                    Label("Eigene Farbe", systemImage: "paintpalette")
                        .foregroundStyle(Color.primary)
                    if !customColorIsAvailable {
                        Image(systemName: "lock.fill")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Pro")
                    }
                    if isCustom {
                        Image(systemName: "checkmark")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(accent.link)
                            .accessibilityHidden(true)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isCustom ? .isSelected : [])
            .accessibilityIdentifier("settings.accent.custom")

            ColorPicker("Eigene Farbe wählen", selection: customColorBinding, supportsOpacity: false)
                .labelsHidden()
        }
        .disabled(!customColorIsAvailable)
    }

    // MARK: - Einzelne Voreinstellung

    /// „Blau“ steht für die Hausfarbe. Rosa bekommt den Farbton seiner Karte,
    /// sonst gliche der Kreis dem roten.
    static func swatchColor(for preset: PasukiColorPreset) -> Color {
        switch preset {
        case .blue:
            return VitaBrand.color
        case .pink:
            return VitaAccent(rawValue: preset.rawValue, customHex: "").base
        default:
            return preset.color
        }
    }

    private func presetButton(_ preset: PasukiColorPreset) -> some View {
        let isSelected = selectedPreset == preset
        let color = Self.swatchColor(for: preset)

        return Button {
            withAnimation(.snappy(duration: 0.2)) { onPresetSelected(preset) }
        } label: {
            ZStack {
                Circle()
                    .fill(color)
                    .frame(width: side, height: side)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(color.vitaOnColor)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(4)
            .overlay {
                Circle()
                    .strokeBorder(isSelected ? Color.primary : .clear, lineWidth: 2)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preset == .blue ? Text("Petrol (Standard)") : Text(preset.title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("settings.accent.\(preset.rawValue)")
    }
}

#Preview {
    @Previewable @State var selection = AppAccentColor.orange
    List {
        PresetColorSelectionView(selection: selection, customHex: "#FFD60A") {
            selection = AppAccentColor(rawValue: $0.rawValue)
        } onCustomColorSelected: { _ in
            selection = .custom
        }
    }
}
