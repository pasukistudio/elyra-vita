import SwiftData
import SwiftUI

// MARK: - TodoListPage

/// Eine Aufgabenliste als Seite: Punktestand, Heute, Jederzeit, Demnächst und
/// Erledigtes. Ein Tipp hakt ab, „Bearbeiten“ macht daraus Ändern und Ordnen.
struct TodoListPage<Switcher: View>: View {
    @Environment(\.modelContext) private var modelContext
    let list: TodoList
    let tasks: [TodoTask]
    let completions: [TaskCompletion]
    let index: TaskCompletionIndex
    let presenter: PlanningPresenter
    let onInvite: () -> Void
    @ViewBuilder var switcher: Switcher

    @State private var isEditing = false
    @State private var newTitle = ""
    @State private var showsEarlier = false
    @State private var showsAllEarlier = false
    @FocusState private var fieldFocused: Bool

    /// So viele frühere Erledigte zeigt der aufgeklappte Teil zuerst.
    private static var earlierLimit: Int { 5 }

    var body: some View {
        let content = TodoListContent(list: list, tasks: tasks, index: index)
        let groups = content.visibleGroups
        List {
            switcher
            if list.countsPoints {
                ChoreScoreCard(
                    list: list, completions: completions, openPoints: content.openPointsToday, onInvite: onInvite
                )
            }
            ForEach(groups) { group in
                section(group, isFirst: group == groups.first, content: content)
            }
            completedSection(content)
        }
        .vitaList()
        // Griffe nur, wo es etwas zu ziehen gibt.
        .environment(\.editMode, .constant(isEditing && movable(content).count > 1 ? .active : .inactive))
        .onChange(of: tasks.isEmpty) { _, isEmpty in if isEmpty { isEditing = false } }
    }

    // MARK: Gruppen

    @ViewBuilder
    private func section(_ group: TodoGroup, isFirst: Bool, content: TodoListContent) -> some View {
        let rows = content.tasks(in: group)
        let draggable = group == .anytime ? movable(content) : []
        let draggableIDs = Set(draggable.map(\.id))
        Section {
            if rows.isEmpty {
                Text(content.open.isEmpty && content.completed.isEmpty && content.ticks.isEmpty
                    ? "Noch keine Aufgaben" : "Heute ist nichts mehr dran.")
                    .foregroundStyle(VitaPalette.quietText)
                    .frame(minHeight: 32)
            }
            ForEach(rows.filter { !draggableIDs.contains($0.id) }) { row($0, content: content) }
            // Aufgaben mit Datum ordnen sich nach dem Datum, die mit Punkten nach dem Plan.
            ForEach(draggable) { row($0, content: content) }
                .onMove { TodoListEditing.move(draggable, from: $0, to: $1, in: list, context: modelContext) }
            if isFirst { entry }
        } header: {
            if isFirst, !tasks.isEmpty {
                VitaEditHeader(title: group.title, isEditing: $isEditing)
            } else {
                VitaListTitle(title: group.title)
            }
        }
        .listRowBackground(VitaPalette.card)
    }

    /// Gewöhnliche Aufgaben ohne Datum in ihrer eigenen Reihenfolge.
    private func movable(_ content: TodoListContent) -> [TodoTask] {
        content.tasks(in: .anytime).filter { !$0.isChore(in: list) && $0.sortDate == nil }
    }

    @ViewBuilder
    private func completedSection(_ content: TodoListContent) -> some View {
        let ticks = content.ticks
        let today = content.completedToday
        let earlier = content.completedEarlier
        if !ticks.isEmpty || !today.isEmpty || !earlier.isEmpty {
            Section {
                ForEach(ticks) { row($0.task, content: content, tick: $0.completion) }
                ForEach(today) { row($0, content: content) }
                if !earlier.isEmpty {
                    DisclosureGroup(isExpanded: $showsEarlier) {
                        ForEach(showsAllEarlier ? earlier : Array(earlier.prefix(Self.earlierLimit))) {
                            row($0, content: content)
                        }
                        if !showsAllEarlier, earlier.count > Self.earlierLimit {
                            Button("Alle \(earlier.count) zeigen") { withAnimation { showsAllEarlier = true } }
                                .frame(minHeight: 32)
                        }
                    } label: {
                        Text("Früher erledigt (\(earlier.count))")
                            .frame(minHeight: 32)
                    }
                    .accessibilityIdentifier("tasks.earlier")
                }
            } header: {
                VitaListTitle(title: "Erledigt")
            }
            .listRowBackground(VitaPalette.card)
        }
    }

    // MARK: Zeile

    private func row(_ task: TodoTask, content: TodoListContent, tick: TaskCompletion? = nil) -> some View {
        let chores = presenter.chores
        let chore = content.chore(for: task, working: chores.working, tick: tick)
        return TodoTaskRow(
            task: task,
            chore: chore,
            isEditing: isEditing,
            onToggle: { toggle(task, chore: chore) },
            onEdit: { presenter.sheet = .editTask(list, task) },
            onDelete: { presenter.pendingTaskDeletion = task },
            onUndo: { presenter.pendingUndo = chore?.undoable },
            onHistory: chore == nil ? nil : { presenter.sheet = .history(list, ChoreHistoryRequest(task: task)) },
            onSkip: chore?.canSkip == true ? { Task { await chores.skip(task, in: modelContext) } } : nil
        )
    }

    private func toggle(_ task: TodoTask, chore: ChoreRowState?) {
        withAnimation(.snappy) {
            TodoListEditing.toggle(task, chore: chore, in: list, actions: presenter.chores, context: modelContext) {
                presenter.pendingUndo = $0
            }
        }
        // Aufgaben mit Punkten melden sich selbst (`ChoreUndoToast`).
        guard chore == nil, task.isCompleted else { return }
        let (list, context) = (list, modelContext)
        VitaUndoToast.shared.show("„\(task.title)“ erledigt", systemImage: "checkmark.circle.fill") {
            guard task.modelContext != nil, !task.isDeleted, task.isCompleted else { return }
            TodoListEditing.toggle(task, chore: nil, in: list, actions: ChoreActions(), context: context) { _ in }
        }
    }

    // MARK: Neue Aufgabe

    private var entry: some View {
        VitaEntryRow(
            prompt: "Neue Aufgabe",
            text: $newTitle,
            isFocused: $fieldFocused,
            addLabel: "Aufgabe zu \(list.name) hinzufügen",
            detailsLabel: "Mit Datum und Notiz anlegen",
            onDetails: list.countsPoints ? nil : openEditor,
            onAdd: add
        )
    }

    private var trimmedTitle: String {
        newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func add() {
        guard !trimmedTitle.isEmpty else { return }
        if list.countsPoints {
            // Punkte-Liste: Plan und Punkte gleich im Editor festlegen.
            openEditor()
        } else if TodoListEditing.add(title: trimmedTitle, to: list, tasks: tasks, in: modelContext) {
            newTitle = ""
            fieldFocused = true
        }
    }

    private func openEditor() {
        let title = trimmedTitle
        presenter.sheet = .newTask(list, TodoTaskDraft(title: title) { [$newTitle] in
            if $newTitle.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines) == title {
                $newTitle.wrappedValue = ""
            }
        })
        fieldFocused = false
    }
}
