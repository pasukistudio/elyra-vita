import SwiftUI

// MARK: - VitaCheckRow

/// Zeile zum Abhaken: Die ganze Zeile ist die Schaltfläche, der Kreis steht
/// rechts. Solange „Bearbeiten“ an ist (`onEdit`), öffnet ein Tipp das
/// Änderungsblatt. Bei sehr großer Schrift gehört die Breite dem Namen: ohne
/// Symbol, die Angabe rechts rückt darunter.
struct VitaCheckRow<Details: View, Trailing: View>: View {
    let title: String
    var systemImage: String?
    var tone: VitaTone = .petrol
    /// Frei gewählte Farbe des Symbols statt des Tons, z. B. die einer Gewohnheit.
    var symbolColor: Color?
    let isDone: Bool
    var isWorking = false
    /// Gerade nichts abzuhaken: Pfeil statt Kreis, ein Tipp öffnet (`onEdit`).
    var isResting = false
    /// Alles unter und neben dem Namen, für VoiceOver in einem Satz.
    var spokenDetails = ""
    /// Zustand für VoiceOver; ohne Angabe „erledigt“ oder „offen“.
    var spokenState: String?
    var hint = ""
    /// Gesetzt, solange „Bearbeiten“ an ist.
    var onEdit: (() -> Void)?
    let onToggle: () -> Void
    @ViewBuilder var details: Details
    @ViewBuilder var trailing: Trailing
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        Button(action: onEdit ?? onToggle) {
            HStack(spacing: VitaSpacing.medium) {
                if let systemImage, !isLarge {
                    if let symbolColor {
                        VitaSymbolField(systemImage: systemImage, color: symbolColor)
                    } else {
                        VitaSymbolField(systemImage: systemImage, tone: tone)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(isDone ? VitaPalette.quietText : Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    details
                    if isLarge { trailing }
                }
                .multilineTextAlignment(.leading)
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                Spacer(minLength: 0)
                if !isLarge { trailing }
                mark
            }
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenDetails.isEmpty ? title : "\(title), \(spokenDetails)")
        .accessibilityValue(isWorking ? "wird abgehakt" : spokenState ?? (isDone ? "erledigt" : "offen"))
        .accessibilityHint(onEdit == nil ? hint : "Öffnet zum Ändern")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { (onEdit ?? onToggle)() }
    }

    @ViewBuilder
    private var mark: some View {
        Group {
            if isWorking {
                ProgressView()
            } else if isResting {
                VitaChevron()
            } else if onEdit != nil {
                Image(systemName: "pencil")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.tint)
            } else {
                VitaCheckmark(isOn: isDone).font(.title2)
            }
        }
        .frame(minWidth: 28, minHeight: 28)
    }
}

// MARK: - VitaEntryRow

/// Eingabezeile wie „Neue Erinnerung“: Plus, Feld und bei Text „Hinzufügen“.
struct VitaEntryRow: View {
    let prompt: String
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding
    /// Genauer Name des Knopfs für VoiceOver.
    let addLabel: String
    /// Öffnet das ganze Blatt mit dem Text, für Datum, Notiz und mehr.
    var detailsLabel = ""
    var onDetails: (() -> Void)?
    let onAdd: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let hasText = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let layout = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: VitaSpacing.medium))
        layout {
            HStack(spacing: VitaSpacing.medium) {
                Image(systemName: "plus")
                    .font(.body.bold())
                    .foregroundStyle(.tint)
                    .frame(minWidth: isLarge ? nil : 44)
                    .accessibilityHidden(true)
                TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(.tint))
                    .fontWeight(.medium)
                    .focused(isFocused)
                    .submitLabel(.done)
                    .onSubmit(onAdd)
                    .frame(minHeight: 44)
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            }
            if hasText {
                HStack(spacing: VitaSpacing.small) {
                    if let onDetails {
                        Button(detailsLabel, systemImage: "slider.horizontal.3", action: onDetails)
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    Button("Hinzufügen", action: onAdd)
                        .fontWeight(.semibold)
                        .frame(minHeight: 44)
                        .accessibilityLabel(addLabel)
                }
                .buttonStyle(.borderless)
                .fixedSize()
            }
        }
        .listRowInsets(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { isFocused.wrappedValue = true }
    }
}

// MARK: - VitaListTitle

/// Überschrift einer Gruppe in einer Liste, wie bei `VitaEditHeader`.
struct VitaListTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.title3.bold())
            .foregroundStyle(Color.primary)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }
}
