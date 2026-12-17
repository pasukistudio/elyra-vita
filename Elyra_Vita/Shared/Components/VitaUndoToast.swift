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
        let color: Color
        /// Ansage für VoiceOver, z. B. „250 Milliliter Wasser hinzugefügt“.
        let announcement: String
        let undo: () -> Void
    }

    private(set) var item: Item?

    func show(_ message: String, systemImage: String, color: Color, announcement: String? = nil,
              undo: @escaping () -> Void) {
        item = Item(message: message, systemImage: systemImage, color: color,
                    announcement: announcement ?? message, undo: undo)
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

/// Kapsel unten mit Text und „Rückgängig“; gleiches Aussehen wie nach dem
/// Abhaken einer Aufgabe mit Punkten.
struct VitaUndoCapsule<Message: View>: View {
    let systemImage: String
    let color: AnyShapeStyle
    let announcement: String
    @ViewBuilder let message: () -> Message
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: VitaSpacing.medium) {
            Label {
                message()
            } icon: {
                Image(systemName: systemImage)
                    .foregroundStyle(color)
            }
            .font(.subheadline.weight(.semibold))
            .lineLimit(2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(announcement)

            Button("Rückgängig", action: onUndo)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
                .accessibilityIdentifier("undoToast.undo")
        }
        .padding(.horizontal, VitaSpacing.large)
        .padding(.vertical, VitaSpacing.small)
        .frame(minHeight: 44)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, VitaSpacing.page)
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
                    VitaUndoCapsule(
                        systemImage: item.systemImage,
                        color: AnyShapeStyle(item.color.vitaReadable),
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
                        try? await Task.sleep(for: .seconds(voiceOver ? 10 : 5))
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
