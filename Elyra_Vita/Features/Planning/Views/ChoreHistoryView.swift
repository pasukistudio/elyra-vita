import SwiftData
import SwiftUI

// MARK: - ChoreHistoryView

/// Verlauf der Erledigungen einer Liste (oder einer Aufgabe): wer, wann, wie
/// viele Punkte, dazu ausgelassene Runden. Alle im Haushalt sehen dasselbe;
/// eigene Haken und eigenes Auslassen lassen sich 48 Stunden lang zurücknehmen.
struct ChoreHistoryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.elyraAccentColor) private var accentColor
    @Query(sort: \TaskCompletion.createdAt, order: .reverse) private var allCompletions: [TaskCompletion]
    @State private var actions = ChoreActions()
    @State private var pendingUndo: TaskCompletion?

    let list: TodoList
    /// Nur diese Aufgabe; nil für die ganze Liste.
    var task: TodoTask?

    private var completions: [TaskCompletion] {
        allCompletions.filter { $0.listID == list.id && (task == nil || $0.taskID == task?.id) }
    }

    /// Nach dem Tag des Abhakens, neueste zuerst.
    private var days: [(day: String, items: [TaskCompletion])] {
        let grouped = Dictionary(grouping: completions, by: \.doneOn)
        return grouped.keys.sorted(by: >).map { day in
            (day, grouped[day, default: []].sorted { $0.createdAt > $1.createdAt })
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if completions.isEmpty {
                    ContentUnavailableView(
                        "Noch nichts erledigt",
                        systemImage: "clock.arrow.circlepath",
                        description: Text("Sobald jemand im Haushalt eine Aufgabe mit Punkten abhakt, steht es hier.")
                    )
                } else {
                    ForEach(days, id: \.day) { group in
                        Section(dayTitle(group.day)) {
                            ForEach(group.items) { completion in
                                row(completion)
                            }
                        }
                    }
                }
                Section {
                } footer: {
                    Text("Alle im Haushalt sehen diesen Verlauf. Eigene Haken und Ausgelassenes kannst du 48 Stunden lang zurücknehmen.")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(task?.title ?? "Verlauf")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .choreAlerts(actions: actions, pendingUndo: $pendingUndo)
            .task {
                if HouseholdService.shared.households.isEmpty { await HouseholdService.shared.load() }
            }
        }
    }

    private func row(_ completion: TaskCompletion) -> some View {
        let me = ChoreNames.me
        let canUndo = TodoRecurrenceRules.canUndo(userID: completion.userID, createdAt: completion.createdAt, me: me)
        return HStack(spacing: VitaSpacing.medium) {
            VStack(alignment: .leading, spacing: 2) {
                Text(completion.title)
                    .font(.body)
                Text("\(ChoreNames.name(for: completion.userID, me: me)) · \(ChoreFormat.time(completion.createdAt))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: VitaSpacing.small)
            if actions.working.contains(completion.taskID) {
                ProgressView()
            } else if completion.isSkipped {
                Text("ausgelassen")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Text("+\(completion.points)")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(accentColor)
            }
        }
        .accessibilityElement(children: .combine)
        .swipeActions {
            if canUndo {
                Button("Zurücknehmen", systemImage: "arrow.uturn.backward") { pendingUndo = completion }
                    .tint(.orange)
            }
        }
        .contextMenu {
            if canUndo {
                Button(
                    completion.isSkipped ? "Auslassen zurücknehmen" : "Haken zurücknehmen",
                    systemImage: "arrow.uturn.backward"
                ) { pendingUndo = completion }
            }
        }
    }

    private func dayTitle(_ day: String) -> String {
        guard let date = PlainDay.date(from: day) else { return day }
        let text = ChoreFormat.day(date)
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

// MARK: - Gemeinsam für Listen mit Punkten

/// Öffnet den Verlauf einer Liste (task nil) oder einer Aufgabe.
struct ChoreHistoryRequest: Identifiable {
    let id = UUID()
    let task: TodoTask?
}

/// Was ein Tipp auf den Kreis einer Aufgabe mit Punkten tut.
@MainActor
enum ChoreToggle {
    static func run(
        task: TodoTask, state: ChoreRowState, actions: ChoreActions, context: ModelContext,
        askUndo: (TaskCompletion) -> Void
    ) {
        // Heute abgehakt: Antippen bietet das Zurücknehmen an, solange es geht.
        if let today = state.doneToday {
            if state.canUndoDoneToday {
                askUndo(today)
            } else if state.isOnDemand || state.isOnce {
                actions.errorMessage = state.isOnce
                    ? "Das ist schon erledigt. Zurücknehmen kann nur, wer abgehakt hat."
                    : "Zurücknehmen kann nur, wer abgehakt hat."
            } else {
                actions.errorMessage = today.userID == ChoreNames.me
                    ? "Heute ist schon abgehakt. Das nächste Mal geht ab morgen."
                    : "Heute schon erledigt. Zurücknehmen kann nur, wer abgehakt hat."
            }
            return
        }
        // x-mal pro Woche/Monat, heute schon abgehakt: Der eigene Haken von
        // heute lässt sich zurücknehmen, ein zweiter geht erst morgen.
        if let count = state.count, !count.isComplete, count.doneToday {
            if state.canUndoLast, let last = state.last, last.doneOn == count.today {
                askUndo(last)
            } else {
                actions.errorMessage = "Heute ist schon abgehakt. Das nächste Mal geht ab morgen."
            }
            return
        }
        if state.isDoneForCurrentDue {
            if state.canUndoLast, let last = state.last {
                askUndo(last)
            } else {
                actions.errorMessage = state.isOnce
                    ? "Das ist schon erledigt." : "Das ist für diese Runde schon erledigt."
            }
            return
        }
        Task { await actions.complete(task, in: context) }
    }
}

private struct ChoreAlerts: ViewModifier {
    @Environment(\.modelContext) private var modelContext
    let actions: ChoreActions
    @Binding var pendingUndo: TaskCompletion?

    func body(content: Content) -> some View {
        @Bindable var actions = actions
        content
            .vitaMessageAlert("Abhaken", message: $actions.errorMessage)
            .alert(
                pendingUndo?.isSkipped == true ? "Auslassen zurücknehmen?" : "Haken zurücknehmen?",
                isPresented: $pendingUndo.isPresent, presenting: pendingUndo
            ) { completion in
                Button("Zurücknehmen", role: .destructive) {
                    Task { await actions.undo(completion, in: modelContext) }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: { completion in
                if completion.isSkipped {
                    Text("„\(completion.title)“ ist dann wieder offen.")
                } else {
                    Text("Der Haken bei „\(completion.title)“ von \(ChoreFormat.moment(completion.createdAt)) wird entfernt, und \(completion.points == 1 ? "der Punkt geht" : "die \(completion.points) Punkte gehen") weg.")
                }
            }
    }
}

extension View {
    /// Fehlermeldungen beim Abhaken und die Rückfrage vor dem Zurücknehmen.
    func choreAlerts(actions: ChoreActions, pendingUndo: Binding<TaskCompletion?>) -> some View {
        modifier(ChoreAlerts(actions: actions, pendingUndo: pendingUndo))
    }
}
