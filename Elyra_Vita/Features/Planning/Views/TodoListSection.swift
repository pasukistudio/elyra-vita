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
    /// Eingeklappt zeigt der Abschnitt nur seinen Kopf mit der Zahl offener Aufgaben.
    var isCollapsed = false
    var onToggleCollapse: () -> Void = {}
    /// Verschieben um einen Platz; nil am Rand.
    var onMoveUp: (() -> Void)?
    var onMoveDown: (() -> Void)?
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

    var body: some View {
        // Einmal je Darstellung: Erledigungen nach Aufgabe und die Einteilung.
        let content = TodoListContent(list: list, tasks: tasks, completions: completions)
        let completedCount = content.completed.count
        // Offen zählt bei Aufgaben mit Punkten nur, was heute dran ist (bei einer
        // Anzahl je Woche oder Monat: erst, wenn es knapp wird).
        let openCount = content.groups.openCount
        Section {
            header(openCount: openCount)

            if !isCollapsed {
                rows(content, completedCount: completedCount)
            }
        }
    }

    /// Kopf der Liste: links der Pfeil zum Ein- und Ausklappen (wie Ordner in
    /// „Dateien“), daneben der Link in die Liste.
    private func header(openCount: Int) -> some View {
        HStack(spacing: VitaSpacing.small) {
            collapseButton
            NavigationLink(value: PlanningRoute.todoList(list)) {
                VitaListHeader(
                    title: list.name,
                    systemImage: "checklist",
                    color: VitaPalette.tasks,
                    detail: "\(openCount) offen",
                    listID: list.id
                )
            }
            .accessibilityAction(named: isCollapsed ? "Aufklappen" : "Einklappen", onToggleCollapse)
            .accessibilityActions {
                if let onMoveUp { Button("Nach oben", action: onMoveUp) }
                if let onMoveDown { Button("Nach unten", action: onMoveDown) }
            }
        }
        .listRowInsets(EdgeInsets(top: 0, leading: VitaSpacing.small, bottom: 0, trailing: VitaSpacing.large))
        .swipeActions(allowsFullSwipe: false) {
            Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
                .tint(.red)
            Button("Bearbeiten", systemImage: "pencil", action: onEdit)
            if let onShare, !SharedLists.isShared(list.id) {
                Button("Teilen", systemImage: "person.2", action: onShare).tint(.indigo)
            }
        }
        .contextMenu {
            Button(
                isCollapsed ? "Aufklappen" : "Einklappen",
                systemImage: isCollapsed ? "chevron.down" : "chevron.up",
                action: onToggleCollapse
            )
            if onMoveUp != nil || onMoveDown != nil {
                Section {
                    if let onMoveUp { Button("Nach oben", systemImage: "arrow.up", action: onMoveUp) }
                    if let onMoveDown { Button("Nach unten", systemImage: "arrow.down", action: onMoveDown) }
                }
            }
            Section {
                Button("Bearbeiten", systemImage: "pencil", action: onEdit)
                if let onShare, !SharedLists.isShared(list.id) {
                    Button("Im Haushalt teilen", systemImage: "person.2", action: onShare)
                }
                Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
            }
        }
    }

    private var collapseButton: some View {
        Button(action: onToggleCollapse) {
            Image(systemName: "chevron.down")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                .frame(minWidth: 28, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(list.name)
        .accessibilityValue(isCollapsed ? "eingeklappt" : "aufgeklappt")
        .accessibilityHint(isCollapsed ? "Aufgaben zeigen" : "Aufgaben ausblenden")
        .accessibilityIdentifier("todoList.collapse")
    }

    /// Alles unter dem Kopf: Punktestand, Eingabefeld und Aufgaben.
    @ViewBuilder
    private func rows(_ content: TodoListContent, completedCount: Int) -> some View {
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

        openRows(content)

        if completedCount > 0 {
            completedToggle(count: completedCount)
            ForEach(TodoCompletedPreview.visible(content.completed, expanded: showsCompleted)) { task in
                taskRow(task, content: content)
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

    /// Offene Aufgaben; in Punkte-Listen in Abschnitten wie in der Listenansicht,
    /// hier kompakt mit kleinen Kopfzeilen innerhalb der Karte.
    @ViewBuilder
    private func openRows(_ content: TodoListContent) -> some View {
        if content.groups.isSplit {
            ForEach(content.visibleSections) { section in
                let rows = section.tasks(in: content.groups)
                Group {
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
                        ForEach(content.ticks) {
                            taskRow($0.task, content: content, section: section, tick: $0.completion)
                        }
                    } else {
                        ForEach(rows) { taskRow($0, content: content, section: section) }
                    }
                }
            }
        } else {
            ForEach(content.open) { taskRow($0, content: content) }
        }
    }

    /// Klappt die erledigten Aufgaben auf oder zu.
    private func completedToggle(count completedCount: Int) -> some View {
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
        _ task: TodoTask, content: TodoListContent, section: ChoreSection? = nil, tick: TaskCompletion? = nil
    ) -> some View {
        let chore = content.chore(for: task, working: presenter.chores.working, section: section, tick: tick)
        return TodoTaskRow(
            task: task,
            chore: chore,
            onToggle: {
                TodoListEditing.toggle(task, chore: chore, in: list, actions: presenter.chores, context: modelContext) {
                    presenter.pendingUndo = $0
                }
            },
            onEdit: { presenter.sheet = .editTask(list, task) },
            onDelete: { presenter.pendingTaskDeletion = task },
            onUndo: { presenter.pendingUndo = chore?.undoable },
            onHistory: chore == nil ? nil : { presenter.sheet = .history(list, ChoreHistoryRequest(task: task)) },
            onSkip: chore?.canSkip == true ? { Task { await presenter.chores.skip(task, in: modelContext) } } : nil
        )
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
        if TodoListEditing.add(title: title, to: list, tasks: tasks, in: modelContext) {
            newTask = ""
        }
    }
}
