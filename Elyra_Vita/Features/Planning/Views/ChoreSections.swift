import SwiftData
import SwiftUI

// MARK: - Abschnitte einer Liste mit Punkten

/// Die Abschnitte einer Punkte-Liste in fester Reihenfolge, für die
/// Planungsseite und die Listenansicht gleich.
enum ChoreSection: CaseIterable, Identifiable {
    case due, thisWeek, thisMonth, onDemand, later, doneToday, other

    var id: Self { self }

    var title: String {
        switch self {
        case .due: "Heute dran"
        case .thisWeek: "Diese Woche"
        case .thisMonth: "Diesen Monat"
        case .onDemand: "Bei Bedarf"
        case .later: "Später"
        case .doneToday: "Erledigt heute"
        case .other: "Ohne Punkte"
        }
    }

    /// Zählt bei „x offen“ mit (siehe `ChoreDayGroups.openCount`).
    var countsAsOpen: Bool {
        self == .due || self == .other
    }

    func tasks(in groups: ChoreDayGroups) -> [TodoTask] {
        switch self {
        case .due: groups.due
        case .thisWeek: groups.thisWeek
        case .thisMonth: groups.thisMonth
        case .onDemand: groups.onDemand
        case .later: groups.later
        case .doneToday: groups.doneToday
        case .other: groups.other
        }
    }
}

/// Kopfzeile eines Abschnitts. Gezählt werden „Heute dran“ und „Ohne Punkte“,
/// genau das, was die Listenkopfzeile als „x offen“ zusammenzählt; der Abschnitt
/// ist für VoiceOver eine Überschrift.
struct ChoreSectionHeader: View {
    let section: ChoreSection
    /// Anzahl der Aufgaben in diesem Abschnitt.
    var count: Int?

    var body: some View {
        Group {
            if let count, section.countsAsOpen {
                Text("\(section.title) · \(count)")
                    .accessibilityLabel("\(section.title), \(count)")
            } else {
                Text(section.title)
            }
        }
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Hinweis nach dem Abhaken

/// Der zuletzt eigene Haken (oder das Auslassen), für den kurzen Hinweis
/// „Erledigt +3 · Rückgängig“ bzw. „Ausgelassen · Rückgängig“.
@MainActor
@Observable
final class ChoreUndoToast {
    static let shared = ChoreUndoToast()

    private(set) var completion: TaskCompletion?

    func show(_ completion: TaskCompletion) {
        self.completion = completion
    }

    func hide(_ id: UUID? = nil) {
        guard id == nil || completion?.id == id else { return }
        completion = nil
    }
}

/// Kapsel am unteren Rand: wenige Sekunden nach dem Abhaken, mit Rückgängig.
private struct ChoreUndoToastModifier: ViewModifier {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var toast = ChoreUndoToast.shared
    @State private var actions = ChoreActions()

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let completion = toast.completion {
                    capsule(completion)
                        .padding(.bottom, VitaSpacing.medium)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .task(id: completion.id) {
                            // Mit VoiceOver etwas länger, damit „Rückgängig“ erreichbar bleibt.
                            try? await Task.sleep(for: .seconds(voiceOver ? 10 : 4))
                            withAnimation(.snappy) { toast.hide(completion.id) }
                        }
                }
            }
            .animation(.snappy, value: toast.completion?.id)
            .sensoryFeedback(.success, trigger: toast.completion?.id) { _, new in new != nil }
            .vitaMessageAlert("Abhaken", message: $actions.errorMessage)
    }

    private func capsule(_ completion: TaskCompletion) -> some View {
        HStack(spacing: VitaSpacing.medium) {
            Label {
                if completion.isSkipped {
                    Text("Ausgelassen")
                } else {
                    Text("Erledigt \(Text("+\(completion.points)").foregroundStyle(.tint).monospacedDigit())")
                }
            } icon: {
                Image(systemName: completion.isSkipped ? "forward.end.circle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(completion.isSkipped ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
            }
            .font(.subheadline.weight(.semibold))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(announcement(for: completion))

            Button("Rückgängig") {
                let target = completion
                withAnimation(.snappy) { toast.hide(target.id) }
                Task { await actions.undo(target, in: modelContext) }
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, VitaSpacing.large)
        .padding(.vertical, VitaSpacing.small)
        .frame(minHeight: 44)
        .glassEffect(.regular.interactive(), in: .capsule)
        .onAppear {
            AccessibilityNotification.Announcement(announcement(for: completion)).post()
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
