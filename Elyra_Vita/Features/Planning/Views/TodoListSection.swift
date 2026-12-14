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
    let onEdit: () -> Void
    let onDelete: () -> Void
    /// Nur wenn Teilen verfügbar ist (mit angemeldetem Konto).
    var onShare: (() -> Void)?

    @State private var newTask = ""
    @State private var editingTask: TodoTask?
    @State private var pendingTaskDeletion: TodoTask?
    @FocusState private var fieldFocused: Bool

    /// Erledigte stehen eingeklappt unter den offenen, damit die Seite nicht mit
    /// jeder abgehakten Aufgabe länger wird. Zustand je Liste für die Sitzung.
    @State private var showsCompleted = false

    private var openTasks: [TodoTask] {
        tasks.filter { !$0.isCompleted }.sorted(by: TodoTask.isInOpenOrder)
    }

    private var completedCount: Int {
        tasks.filter(\.isCompleted).count
    }

    var body: some View {
        Section {
            NavigationLink {
                TodoListDetailView(list: list)
            } label: {
                VitaListHeader(
                    title: list.name,
                    systemImage: "checklist",
                    color: VitaPalette.tasks,
                    detail: "\(openTasks.count) offen",
                    listID: list.id
                )
            }
            .swipeActions {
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

            HStack {
                TextField("Neue Aufgabe", text: $newTask)
                    .submitLabel(.done)
                    .focused($fieldFocused)
                    .autocorrectionDisabled()
                    .onSubmit {
                        add()
                        fieldFocused = true
                    }
                Button(action: add) {
                    Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(accentColor)
                }
                .buttonStyle(.borderless)
                .disabled(newTask.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("Aufgabe zu \(list.name) hinzufügen")
            }

            ForEach(openTasks) { task in
                taskRow(task)
            }

            if completedCount > 0 {
                completedToggle
                ForEach(TodoCompletedPreview.visible(tasks, expanded: showsCompleted)) { task in
                    taskRow(task)
                }
                if showsCompleted, completedCount > TodoCompletedPreview.limit {
                    NavigationLink {
                        TodoListDetailView(list: list)
                    } label: {
                        Text("Alle \(completedCount) erledigten in der Liste")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .sheet(item: $editingTask) { task in
            TodoTaskEditorView(list: list, task: task)
                .presentationDetents([.medium, .large])
                .vitaSheetBackground()
                .presentationDragIndicator(.visible)
        }
        .vitaDeleteConfirmation("Aufgabe löschen?", item: $pendingTaskDeletion, style: .alert) { task in
            Text("\"\(task.title)\" wird dauerhaft aus dieser Liste entfernt.")
        } delete: { task in
            modelContext.delete(task)
            PersistenceErrorReporter.save(modelContext, operation: "To-do löschen")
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

    private func taskRow(_ task: TodoTask) -> some View {
        TodoTaskRow(
            task: task,
            onToggle: { toggle(task) },
            onEdit: { editingTask = task },
            onDelete: { pendingTaskDeletion = task }
        )
    }

    private func toggle(_ task: TodoTask) {
        task.update(isCompleted: !task.isCompleted)
        list.updatedAt = .now
        PersistenceErrorReporter.save(modelContext, operation: "To-do aktualisieren")
    }

    private func add() {
        let title = newTask.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let next = (tasks.map(\.sortOrder).max() ?? -1) + 1
        modelContext.insert(TodoTask(listID: list.id, title: title, sortOrder: next))
        list.updatedAt = .now
        if PersistenceErrorReporter.save(modelContext, operation: "To-do hinzufügen") {
            newTask = ""
        }
    }
}
