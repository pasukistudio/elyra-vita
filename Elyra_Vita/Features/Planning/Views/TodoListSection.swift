import SwiftData
import SwiftUI

// MARK: - TodoListSection

/// Eine To-do-Liste direkt auf der Planungsseite: abhaken und Aufgaben
/// eintippen, ohne die Liste erst zu öffnen.
struct TodoListSection: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.elyraAccentColor) private var accentColor

    let list: TodoList
    let tasks: [TodoTask]
    let presenter: PlanningPresenter
    let onEdit: () -> Void
    let onDelete: () -> Void
    /// Nur wenn Teilen verfügbar ist (mit angemeldetem Konto).
    var onShare: (() -> Void)?

    @Query(sort: \TaskCompletion.createdAt, order: .reverse) private var completions: [TaskCompletion]
    @State private var newTask = ""
    @FocusState private var fieldFocused: Bool

    /// Erledigte stehen eingeklappt unter den offenen, damit die Seite nicht mit
    /// jeder abgehakten Aufgabe länger wird. Zustand je Liste für die Sitzung.
    @State private var showsCompleted = false

    /// Aufgaben mit Punkten bleiben immer offen; ihr Haken gilt nur der aktuellen Runde.
    private var openTasks: [TodoTask] {
        tasks.filter { !$0.isCompleted || $0.isChore(in: list) }.sorted(by: TodoTask.isInOpenOrder)
    }

    private var completedTasks: [TodoTask] {
        tasks.filter { $0.isCompleted && !$0.isChore(in: list) }
    }

    private var completedCount: Int {
        completedTasks.count
    }

    var body: some View {
        // Einmal je Darstellung: Erledigungen nach Aufgabe und die Einteilung.
        let index = TaskCompletionIndex(completions)
        let groups = ChoreDayGroups(openTasks, in: list, index: index)
        // Offen zählt bei Aufgaben mit Punkten nur, was heute dran ist (bei einer
        // Anzahl je Woche oder Monat: erst, wenn es knapp wird).
        let openCount = groups.openCount
        Section {
            NavigationLink(value: PlanningRoute.todoList(list)) {
                VitaListHeader(
                    title: list.name,
                    systemImage: "checklist",
                    color: VitaPalette.tasks,
                    detail: "\(openCount) offen",
                    listID: list.id
                )
            }
            .swipeActions(allowsFullSwipe: false) {
                Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
                    .tint(.red)
                Button("Bearbeiten", systemImage: "pencil", action: onEdit)
                if let onShare, !SharedLists.isShared(list.id) {
                    Button("Teilen", systemImage: "person.2", action: onShare).tint(.indigo)
                }
            }
            .contextMenu {
                Button("Bearbeiten", systemImage: "pencil", action: onEdit)
                if let onShare, !SharedLists.isShared(list.id) {
                    Button("Im Haushalt teilen", systemImage: "person.2", action: onShare)
                }
                Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
            }

            if list.countsPoints {
                ChoreScoreCard(list: list, completions: completions)
            }

            HStack {
                TextField("Neue Aufgabe", text: $newTask)
                    .submitLabel(.done)
                    .focused($fieldFocused)
                    .autocorrectionDisabled()
                    .onSubmit {
                        add()
                        // In Punkte-Listen öffnet sich der Editor; die Tastatur darf gehen.
                        fieldFocused = !list.countsPoints
                    }
                Button(action: add) {
                    Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(accentColor)
                }
                .buttonStyle(.borderless)
                .disabled(newTask.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("Aufgabe zu \(list.name) hinzufügen")
            }

            openRows(groups, index: index)

            if completedCount > 0 {
                completedToggle
                ForEach(TodoCompletedPreview.visible(completedTasks, expanded: showsCompleted)) { task in
                    taskRow(task, index: index)
                }
                if showsCompleted, completedCount > TodoCompletedPreview.limit {
                    NavigationLink(value: PlanningRoute.todoList(list)) {
                        Text("Alle \(completedCount) erledigten in der Liste")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    /// Offene Aufgaben; in Punkte-Listen in Abschnitten wie in der Listenansicht,
    /// hier kompakt mit kleinen Kopfzeilen innerhalb der Karte.
    @ViewBuilder
    private func openRows(_ groups: ChoreDayGroups, index: TaskCompletionIndex) -> some View {
        if groups.isSplit {
            ForEach(ChoreSection.allCases) { section in
                let rows = section.tasks(in: groups)
                if section == .due || !rows.isEmpty {
                    ChoreSectionHeader(section: section, count: rows.count)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .listRowInsets(EdgeInsets(top: VitaSpacing.medium, leading: VitaSpacing.large, bottom: 0, trailing: VitaSpacing.large))
                        .listRowSeparator(.hidden)
                    if section == .due, rows.isEmpty {
                        Text("Heute ist nichts mehr dran.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if section == .doneToday {
                        ForEach(groups.ticks(index: index, me: ChoreNames.me)) {
                            taskRow($0.task, index: index, section: section, tick: $0.completion)
                        }
                    } else {
                        ForEach(rows) { taskRow($0, index: index, section: section) }
                    }
                }
            }
        } else {
            ForEach(openTasks) { taskRow($0, index: index) }
        }
    }

    /// Klappt die erledigten Aufgaben auf oder zu.
    private var completedToggle: some View {
        Button {
            withAnimation(.snappy) { showsCompleted.toggle() }
        } label: {
            HStack {
                Label("Erledigt (\(completedCount))", systemImage: "checkmark.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(showsCompleted ? 180 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Erledigt, \(completedCount)")
        .accessibilityValue(showsCompleted ? "aufgeklappt" : "eingeklappt")
        .accessibilityHint(showsCompleted ? "Erledigte Aufgaben ausblenden" : "Zuletzt erledigte Aufgaben zeigen")
    }

    private func taskRow(
        _ task: TodoTask, index: TaskCompletionIndex, section: ChoreSection? = nil, tick: TaskCompletion? = nil
    ) -> some View {
        let chore = task.isChore(in: list)
            ? ChoreRowState.make(
                for: task, completions: index[task.id], me: ChoreNames.me,
                isWorking: presenter.chores.working.contains(task.id),
                skipping: SyncCoordinator.shared.skippingAvailable, section: section, tick: tick
            )
            : nil
        return TodoTaskRow(
            task: task,
            chore: chore,
            onToggle: { toggle(task, chore: chore) },
            onEdit: { presenter.sheet = .editTask(list, task) },
            onDelete: { presenter.pendingTaskDeletion = task },
            onUndo: { presenter.pendingUndo = chore?.undoable },
            onHistory: chore == nil ? nil : { presenter.sheet = .history(list, ChoreHistoryRequest(task: task)) },
            onSkip: chore?.canSkip == true ? { Task { await presenter.chores.skip(task, in: modelContext) } } : nil
        )
    }

    private func toggle(_ task: TodoTask, chore: ChoreRowState?) {
        if let chore {
            ChoreToggle.run(task: task, state: chore, actions: presenter.chores, context: modelContext) { presenter.pendingUndo = $0 }
            return
        }
        task.update(isCompleted: !task.isCompleted)
        list.updatedAt = .now
        PersistenceErrorReporter.save(modelContext, operation: "To-do aktualisieren")
    }

    private func add() {
        let title = newTask.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        if list.countsPoints {
            // Geleert wird erst nach dem Speichern; verworfen bleibt der Text im Feld.
            presenter.sheet = .newTask(list, TodoTaskDraft(title: title) { [$newTask] in
                if $newTask.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines) == title {
                    $newTask.wrappedValue = ""
                }
            })
            return
        }
        let next = (tasks.map(\.sortOrder).max() ?? -1) + 1
        modelContext.insert(TodoTask(listID: list.id, title: title, sortOrder: next))
        list.updatedAt = .now
        if PersistenceErrorReporter.save(modelContext, operation: "To-do hinzufügen") {
            newTask = ""
        }
    }
}
