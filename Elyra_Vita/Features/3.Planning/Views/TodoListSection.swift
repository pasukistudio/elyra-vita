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
    /// Nur wenn Teilen verfügbar ist (derzeit Debug-Build mit Konto).
    var onShare: (() -> Void)?

    @State private var newTask = ""
    @State private var editingTask: TodoTask?
    @State private var pendingTaskDeletion: TodoTask?
    @FocusState private var fieldFocused: Bool

    /// Offene Aufgaben in der gemeinsamen Reihenfolge, darunter die erledigten (neueste zuerst).
    private var sortedTasks: [TodoTask] {
        let open = tasks.filter { !$0.isCompleted }.sorted(by: TodoTask.isInOpenOrder)
        let done = tasks.filter(\.isCompleted).sorted {
            ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast)
        }
        return open + done
    }

    var body: some View {
        Section {
            NavigationLink {
                TodoListDetailView(list: list)
            } label: {
                HStack {
                    Text(list.name).font(.title3.weight(.bold))
                    SharedListBadge(listID: list.id)
                    Spacer()
                    Text("\(tasks.filter { !$0.isCompleted }.count) offen")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .swipeActions {
                Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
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

            ForEach(sortedTasks) { task in
                taskRow(task)
            }
        }
        .sheet(item: $editingTask) { task in
            TodoTaskEditorView(list: list, task: task)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .alert("Aufgabe löschen?", isPresented: deletionAlertIsPresented, presenting: pendingTaskDeletion) { task in
            Button("Löschen", role: .destructive) {
                modelContext.delete(task)
                PersistenceErrorReporter.save(modelContext, operation: "To-do löschen")
                pendingTaskDeletion = nil
            }
            Button("Abbrechen", role: .cancel) { pendingTaskDeletion = nil }
        } message: { task in
            Text("\"\(task.title)\" wird dauerhaft aus dieser Liste entfernt.")
        }
    }

    private var deletionAlertIsPresented: Binding<Bool> {
        Binding(
            get: { pendingTaskDeletion != nil },
            set: { if !$0 { pendingTaskDeletion = nil } }
        )
    }

    /// Wie in der Detailansicht: Kreis hakt ab, Tipp auf den Text öffnet das Bearbeiten.
    private func taskRow(_ task: TodoTask) -> some View {
        HStack(spacing: 12) {
            Button { toggle(task) } label: {
                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .vitaCheck(isOn: task.isCompleted)
                    .font(.title3)
                    .foregroundStyle(task.isCompleted ? accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(task.title)
            .accessibilityValue(task.isCompleted ? "erledigt" : "offen")

            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                    .strikethrough(task.isCompleted)
                    .foregroundStyle(task.isCompleted ? .secondary : .primary)
                if let due = task.dueDate, !task.isCompleted {
                    Text(due.formatted(.dateTime.day().month().locale(Locale(identifier: "de_DE"))))
                        .font(.caption)
                        .foregroundStyle(due < Calendar.current.startOfDay(for: .now) ? .red : .secondary)
                }
            }
            Spacer()
        }
        .contentShape(Rectangle())
        .onTapGesture { editingTask = task }
        .swipeActions {
            Button("Löschen", systemImage: "trash", role: .destructive) {
                pendingTaskDeletion = task
            }
            Button("Bearbeiten", systemImage: "pencil") { editingTask = task }
                .tint(.blue)
        }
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
