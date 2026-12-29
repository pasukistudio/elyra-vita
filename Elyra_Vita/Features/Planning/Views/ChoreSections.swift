import SwiftData
import SwiftUI

// MARK: - Hinweis nach dem Abhaken

/// Der zuletzt eigene Haken (oder das Auslassen), für den kurzen Hinweis
/// „Erledigt +3 · Rückgängig“ bzw. „Ausgelassen · Rückgängig“.
@MainActor
@Observable
final class ChoreUndoToast {
    static let shared = ChoreUndoToast()

    private(set) var completion: TaskCompletion?
    @ObservationIgnored private var expiry: Task<Void, Never>?

    /// Läuft hier ab und nicht in der Ansicht: Nur Heute und Aufgaben zeigen den
    /// Hinweis, nach einem Tabwechsel stünde er sonst Stunden später noch da.
    func show(_ completion: TaskCompletion, for duration: Duration? = nil) {
        self.completion = completion
        VitaUndoToast.shared.hide()
        // Mit VoiceOver etwas länger, damit „Rückgängig“ erreichbar bleibt.
        let duration = duration ?? .seconds(UIAccessibility.isVoiceOverRunning ? 10 : 4)
        expiry?.cancel()
        expiry = Task { [weak self, id = completion.id] in
            guard (try? await Task.sleep(for: duration)) != nil else { return }
            self?.hide(id)
        }
    }

    func hide(_ id: UUID? = nil) {
        guard id == nil || completion?.id == id else { return }
        completion = nil
    }
}

/// Meldungsleiste am unteren Rand: wenige Sekunden nach dem Abhaken, mit Rückgängig.
private struct ChoreUndoToastModifier: ViewModifier {
    @Environment(\.modelContext) private var modelContext
    @State private var toast = ChoreUndoToast.shared
    @State private var actions = ChoreActions()

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let completion = toast.completion {
                    bar(completion)
                        .padding(.bottom, VitaSpacing.medium)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: toast.completion?.id)
            .sensoryFeedback(.success, trigger: toast.completion?.id) { _, new in new != nil }
            .vitaMessageAlert("Abhaken", message: $actions.errorMessage)
    }

    private func bar(_ completion: TaskCompletion) -> some View {
        VitaUndoBar(
            systemImage: completion.isSkipped ? "forward.end.circle.fill" : "checkmark.circle.fill",
            announcement: announcement(for: completion)
        ) {
            if completion.isSkipped {
                Text("Ausgelassen")
            } else {
                Text("Erledigt \(Text("+\(completion.points)").foregroundStyle(.tint).monospacedDigit())")
            }
        } onUndo: {
            let target = completion
            withAnimation(.snappy) { toast.hide(target.id) }
            Task { await actions.undo(target, in: modelContext) }
        }
    }

    private func announcement(for completion: TaskCompletion) -> String {
        completion.isSkipped
            ? "„\(completion.title)“ ausgelassen"
            : "„\(completion.title)“ erledigt, plus \(ChoreFormat.points(completion.points))"
    }
}

extension View {
    /// Zeigt nach dem eigenen Abhaken kurz „Erledigt +3 · Rückgängig“, nach
    /// dem Auslassen „Ausgelassen · Rückgängig“.
    func choreUndoToast() -> some View {
        modifier(ChoreUndoToastModifier())
    }
}

/// Eingetippter Titel einer neuen Aufgabe in einer Punkte-Liste: Der Editor
/// öffnet sich damit, um Plan und Punkte festzulegen.
/// Das Feld in der Liste wird erst geleert, wenn die Aufgabe gespeichert ist
/// (`onSaved`); wer den Editor verwirft, findet den Text noch im Feld.
struct TodoTaskDraft: Identifiable {
    let id = UUID()
    let title: String
    var onSaved: () -> Void = {}
}
