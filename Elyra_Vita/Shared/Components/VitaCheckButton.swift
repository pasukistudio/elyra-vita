import SwiftUI

// MARK: - VitaCheckmark

/// Abhak-Symbol: gefüllter Haken in der Akzentfarbe, sonst ein leerer Kreis.
struct VitaCheckmark: View {
    let isOn: Bool
    /// Farbe des leeren Kreises.
    var offStyle = AnyShapeStyle(Color.secondary)
    /// Symbol-Effekt und Haptik beim Umschalten; bei reiner Auswahl aus.
    var feedback = true

    @Environment(\.elyraAccentColor) private var accentColor

    var body: some View {
        if feedback {
            symbol.vitaCheck(isOn: isOn)
        } else {
            symbol
        }
    }

    private var symbol: some View {
        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(isOn ? AnyShapeStyle(accentColor) : offStyle)
    }
}

// MARK: - VitaCheckButton

/// Eigenständiger Abhak-Knopf vor einer Zeile.
struct VitaCheckButton: View {
    let isOn: Bool
    /// Was abgehakt wird, für VoiceOver.
    let label: String
    /// Zustand für VoiceOver; ohne Angabe „erledigt“ oder „offen“.
    var value: String?
    var offStyle = AnyShapeStyle(Color.secondary)
    /// Mindestgröße der Tippfläche.
    var size: CGFloat = 32
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VitaCheckmark(isOn: isOn, offStyle: offStyle)
                .frame(minWidth: size, minHeight: size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(value ?? (isOn ? "erledigt" : "offen"))
    }
}
