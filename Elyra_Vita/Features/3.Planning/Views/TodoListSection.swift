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
    @FocusState private var fieldFocused: Bool

    private var sortedTasks: [TodoTask] {
        tasks.sorted {
            if $0.isCompleted != $1.isCompleted {
                return !$0.isCompleted
            }
            if $0.isCompleted {
                return ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast)
            }
            if $0.sortOrder != $1.sortOrder {
                return $0.sortOrder < $1.sortOrder
            }
            return $0.createdAt < $1.createdAt
        }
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
                Button { toggle(task) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .vitaCheck(isOn: task.isCompleted)
                            .font(.title3)
                            .foregroundStyle(task.isCompleted ? accentColor : .secondary)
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
                }
                .buttonStyle(.plain)
                .swipeActions {
                    Button("Löschen", systemImage: "trash", role: .destructive) {
                        modelContext.delete(task)
                        PersistenceErrorReporter.save(modelContext, operation: "To-do löschen")
                    }
                }
            }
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
