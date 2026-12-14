import SwiftData
import SwiftUI

struct TodoListEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    private let list: TodoList?
    @State private var name: String
    @State private var countsPoints: Bool
    @FocusState private var nameFocused: Bool

    init(list: TodoList? = nil) {
        self.list = list
        _name = State(initialValue: list?.name ?? "")
        _countsPoints = State(initialValue: list?.countsPoints ?? false)
    }

    /// Punkte gibt es nur in geteilten Listen, und erst, wenn der Server sie kennt.
    private var offersPoints: Bool {
        guard let list else { return false }
        return list.countsPoints || (SharedLists.isShared(list.id) && SyncCoordinator.shared.pointsAvailable)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name der To-do-Liste", text: $name)
                    .focused($nameFocused)

                if offersPoints {
                    Section {
                        Toggle("Punkte zählen", systemImage: "star.circle", isOn: $countsPoints)
                    } footer: {
                        Text(countsPoints
                            ? "Wiederkehrende Aufgaben bringen Punkte. Wer zuerst abhakt, bekommt sie; alle im Haushalt sehen, wer was erledigt hat."
                            : "Für wiederkehrende Aufgaben im Haushalt, etwa „jeden Samstag Wäsche“. Wer zuerst abhakt, bekommt die Punkte.")
                    }
                }
            }
            .navigationTitle(list == nil ? "Neue To-do-Liste" : "To-do-Liste")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { nameFocused = list == nil }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(list == nil ? "Anlegen" : "Speichern") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        if let list {
            list.update(name: trimmedName)
            if offersPoints, list.countsPoints != countsPoints {
                list.countsPoints = countsPoints
                list.updatedAt = .now
            }
        } else {
            modelContext.insert(TodoList(name: trimmedName))
        }
        if PersistenceErrorReporter.save(modelContext, operation: "To-do-Liste speichern") {
            Task { await ChoreReminders.refresh(in: modelContext) }
            dismiss()
        }
    }
}
