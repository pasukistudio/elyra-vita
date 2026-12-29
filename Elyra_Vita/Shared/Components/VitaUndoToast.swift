import SwiftUI

// MARK: - VitaUndoToast

/// Kurzer Hinweis nach einer Schnellaktion („250 ml hinzugefügt · Rückgängig“).
/// Wasser und Gewicht melden sich hier, egal aus welchem Blatt sie kommen;
/// jede Seite zeigt den Hinweis über `.vitaUndoToast()` unten an.
@MainActor
@Observable
final class VitaUndoToast {
    static let shared = VitaUndoToast()

    struct Item: Identifiable {
        let id = UUID()
        let message: String
        let systemImage: String
        /// Ansage für VoiceOver, z. B. „250 Milliliter Wasser hinzugefügt“.
        let announcement: String
        let undo: () -> Void
    }

    private(set) var item: Item?

    /// Liefert die Kennung des Hinweises, um ihn vorzeitig auszublenden.
    @discardableResult
    func show(_ message: String, systemImage: String, announcement: String? = nil,
              undo: @escaping () -> Void) -> UUID {
        let item = Item(message: message, systemImage: systemImage,
                        announcement: announcement ?? message, undo: undo)
        self.item = item
        // Beide Hinweise stehen an derselben Stelle: Der neuere gilt.
        ChoreUndoToast.shared.hide()
        return item.id
    }

    func hide(_ id: UUID? = nil) {
        guard id == nil || item?.id == id else { return }
        item = nil
    }

    /// Nimmt die Aktion zurück und blendet den Hinweis aus.
    func performUndo(_ id: UUID) {
        guard let item, item.id == id else { return }
        self.item = nil
        item.undo()
    }
}

// MARK: - Anzeige

/// Meldungsleiste unten mit Text und „Rückgängig“, in der tiefen Kartenfarbe
/// des Akzents. Auch nach dem Abhaken einer Aufgabe mit Punkten.
struct VitaUndoBar<Message: View>: View {
    let systemImage: String
    let announcement: String
    @ViewBuilder let message: () -> Message
    let onUndo: () -> Void

    @Environment(\.vitaAccent) private var accent
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let layout = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: VitaSpacing.medium))
        layout {
            Label {
                message()
            } icon: {
                Image(systemName: systemImage)
                    .foregroundStyle(accent.textButton)
            }
            .font(.subheadline.weight(.medium))
            .lineLimit(isLarge ? 3 : 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(announcement)

            Button(action: onUndo) {
                Text("Rückgängig")
                    .font(.subheadline.bold())
                    .foregroundStyle(accent.textButton)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("undoToast.undo")
        }
        .tint(accent.textButton)
        .foregroundStyle(.white)
        .padding(.horizontal, VitaSpacing.large)
        .padding(.top, isLarge ? VitaSpacing.medium : 0)
        .frame(minHeight: 48)
        .background(accent.card, in: RoundedRectangle(cornerRadius: VitaMetrics.innerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: VitaMetrics.innerRadius, style: .continuous)
                .strokeBorder(.white.opacity(0.12))
        }
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
        .padding(.horizontal, VitaSpacing.page)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .onAppear {
            AccessibilityNotification.Announcement(announcement).post()
        }
    }
}

private struct VitaUndoToastModifier: ViewModifier {
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var toast = VitaUndoToast.shared

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let item = toast.item {
                    VitaUndoBar(
                        systemImage: item.systemImage,
                        announcement: item.announcement
                    ) {
                        Text(item.message)
                    } onUndo: {
                        withAnimation(.snappy) { toast.performUndo(item.id) }
                    }
                    .padding(.bottom, VitaSpacing.medium)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: item.id) {
                        // Mit VoiceOver etwas länger, damit „Rückgängig“ erreichbar bleibt.
                        // Abgebrochen heißt: Dieser Tab ist nicht zu sehen. Dann blendet
                        // ihn der sichtbare aus, sonst wäre der Hinweis sofort weg.
                        guard (try? await Task.sleep(for: .seconds(voiceOver ? 10 : 5))) != nil else { return }
                        withAnimation(.snappy) { toast.hide(item.id) }
                    }
                }
            }
            .animation(.snappy, value: toast.item?.id)
    }
}

extension View {
    /// Zeigt den Hinweis nach Schnellaktionen (Wasser, Gewicht) mit „Rückgängig“.
    func vitaUndoToast() -> some View {
        modifier(VitaUndoToastModifier())
    }
}
