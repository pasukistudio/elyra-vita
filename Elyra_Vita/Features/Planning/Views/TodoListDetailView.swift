import SwiftData
import SwiftUI

struct TodoListDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var allTasks: [TodoTask]
    @Query(sort: \TaskCompletion.createdAt, order: .reverse) private var completions: [TaskCompletion]
    @State private var chores = ChoreActions()
    @State private var historyTask: ChoreHistoryRequest?
    @State private var pendingUndo: TaskCompletion?
    @State private var showingNewTask = false
    @State private var editingTask: TodoTask?
    @State private var inlineTitle = ""
    @State private var completedTasksExpanded = true
    @State private var pendingTaskDeletion: TodoTask?
    /// Neue Aufgabe in einer Punkte-Liste: öffnet den Editor mit dem Titel.
    @State private var draft: TodoTaskDraft?
    @FocusState private var inlineTitleFocused: Bool

    let list: TodoList

    init(list: TodoList) {
        self.list = list
    }

    private var tasks: [TodoTask] {
        allTasks.filter { $0.listID == list.id }
    }

    var body: some View {
        // Einmal je Darstellung: Erledigungen nach Aufgabe und die Einteilung.
        let content = TodoListContent(list: list, tasks: tasks, completions: completions)
        let openTasks = content.open
        // Hier zuletzt erledigte zuerst.
        let completedTasks = content.completed
            .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        List {
            if list.countsPoints {
                Section {
                    ChoreScoreCard(list: list, completions: completions)
                }
            }

            if content.groups.isSplit {
                // Punkte-Liste: echte Abschnitte, gezählt werden „Heute dran“ und „Ohne Punkte“.
                Section {
                    inlineTaskEntry
                }
                choreSections(content)
            } else {
                Section("Offen (\(openTasks.count))") {
                    inlineTaskEntry

                    if openTasks.isEmpty {
                        ContentUnavailableView(
                            "Noch keine Aufgaben",
                            systemImage: "checklist",
                            description: Text("Lege deine erste Aufgabe direkt oben an.")
                        )
                    } else {
                        movableRows(openTasks, content: content)
                    }
                }
            }

            if !completedTasks.isEmpty {
                Section {
                    if completedTasksExpanded {
                        ForEach(completedTasks) { task in
                            taskRow(task, content: content)
                        }
                    }
                } header: {
                    Button {
                        withAnimation {
                            completedTasksExpanded.toggle()
                        }
                    } label: {
                        HStack {
                            Text("Erledigt (\(completedTasks.count))")
                            Spacer()
                            Image(systemName: completedTasksExpanded ? "chevron.up" : "chevron.down")
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(list.name)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                EditButton()
            }
            if list.countsPoints {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        historyTask = ChoreHistoryRequest(task: nil)
                    } label: {
                        Label("Verlauf", systemImage: "clock.arrow.circlepath")
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingNewTask = true
                } label: {
                    Label("Neue Aufgabe", systemImage: "plus")
                }
            }
        }
        .sheet(item: $draft) { draft in
            TodoTaskEditorView(list: list, initialTitle: draft.title, onSaved: draft.onSaved)
                .vitaSheet([.large])
        }
        .sheet(isPresented: $showingNewTask) {
            TodoTaskEditorView(list: list)
                .vitaSheet(list.countsPoints ? [.large] : [.medium, .large])
        }
        .sheet(item: $editingTask) { task in
            TodoTaskEditorView(list: list, task: task)
                .vitaSheet([.medium, .large])
        }
        .sheet(item: $historyTask) { request in
            ChoreHistoryView(list: list, task: request.task)
                .vitaSheet([.medium, .large])
        }
        .choreAlerts(actions: chores, pendingUndo: $pendingUndo)
        .choreUndoToast()
        .task(id: list.countsPoints) {
            if list.countsPoints, HouseholdService.shared.households.isEmpty { await HouseholdService.shared.load() }
        }
        .vitaDeleteConfirmation("Aufgabe löschen?", item: $pendingTaskDeletion, style: .alert) { task in
            Text("\"\(task.title)\" wird dauerhaft aus dieser Liste entfernt.")
        } delete: { task in
            modelContext.delete(task)
            PersistenceErrorReporter.save(modelContext, operation: "To-do löschen")
        }
    }

    /// Heute dran, Diese Woche, Diesen Monat, Später, Erledigt heute, Ohne Punkte.
    @ViewBuilder
    private func choreSections(_ content: TodoListContent) -> some View {
        ForEach(content.visibleSections) { section in
            let rows = section.tasks(in: content.groups)
            Section {
                if section == .due, rows.isEmpty {
                    Text("Heute ist nichts mehr dran.")
                        .foregroundStyle(.secondary)
                }
                if section == .doneToday {
                    ForEach(content.ticks) {
                        taskRow($0.task, content: content, section: section, tick: $0.completion)
                    }
                } else if section == .other {
                    movableRows(rows, content: content)
                } else {
                    ForEach(rows) { taskRow($0, content: content, section: section) }
                }
            } header: {
                ChoreSectionHeader(section: section, count: rows.count)
            }
        }
    }

    private func movableRows(_ rows: [TodoTask], content: TodoListContent) -> some View {
        ForEach(rows) { task in
            taskRow(task, content: content)
                // Aufgaben mit Datum sortieren sich nach dem Datum und springen beim Ziehen zurück.
                .moveDisabled(task.sortDate != nil)
        }
        .onMove { moveTasks(rows, from: $0, to: $1) }
    }

    private var inlineTaskEntry: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus.circle.fill")
                .foregroundStyle(.tint)

            TextField("Aufgabe hinzufügen", text: $inlineTitle)
                .focused($inlineTitleFocused)
                .submitLabel(.done)
                .onSubmit(addInlineTask)

            if !inlineTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("Hinzufügen", systemImage: "arrow.up.circle.fill", action: addInlineTask)
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.tint)
                    .accessibilityLabel("Aufgabe hinzufügen")
            }
        }
        .padding(.vertical, 4)
    }

    private func addInlineTask() {
        let trimmedTitle = inlineTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return }
        if list.countsPoints {
            // Punkte-Liste: Plan und Punkte gleich im Editor festlegen.
            draft = TodoTaskDraft(title: trimmedTitle) { [$inlineTitle] in
                if $inlineTitle.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedTitle {
                    $inlineTitle.wrappedValue = ""
                }
            }
            inlineTitleFocused = false
            return
        }

        // Neue Aufgaben kommen ans Ende der Liste, wie überall sonst.
        if TodoListEditing.add(title: trimmedTitle, to: list, tasks: tasks, in: modelContext) {
            inlineTitle = ""
        }
        inlineTitleFocused = true
    }

    private func taskRow(
        _ task: TodoTask, content: TodoListContent, section: ChoreSection? = nil, tick: TaskCompletion? = nil
    ) -> some View {
        let chore = content.chore(for: task, working: chores.working, section: section, tick: tick)
        return TodoTaskRow(
            task: task,
            showsDetails: true,
            chore: chore,
            onToggle: {
                TodoListEditing.toggle(task, chore: chore, in: list, actions: chores, context: modelContext) {
                    pendingUndo = $0
                }
            },
            onEdit: { editingTask = task },
            onDelete: { pendingTaskDeletion = task },
            onUndo: { pendingUndo = chore?.undoable },
            onHistory: chore == nil ? nil : { historyTask = ChoreHistoryRequest(task: task) },
            onSkip: chore?.canSkip == true ? { Task { await chores.skip(task, in: modelContext) } } : nil
        )
    }

    private func moveTasks(_ rows: [TodoTask], from source: IndexSet, to destination: Int) {
        var reordered = rows
        reordered.move(fromOffsets: source, toOffset: destination)
        for (index, task) in reordered.enumerated() {
            task.sortOrder = index
            task.updatedAt = .now
        }
        list.updatedAt = .now
        PersistenceErrorReporter.save(modelContext, operation: "To-do sortieren")
    }
}
