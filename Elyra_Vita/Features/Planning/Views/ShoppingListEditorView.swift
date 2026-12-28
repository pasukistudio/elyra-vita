import SwiftData
import SwiftUI

// MARK: - ShoppingListEditorView

struct ShoppingListEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let list: ShoppingList?
    /// Nach dem Anlegen: Die Seite zeigt die neue Liste.
    private let onCreated: (UUID) -> Void
    @State private var name: String
    @FocusState private var nameFocused: Bool

    init(list: ShoppingList? = nil, onCreated: @escaping (UUID) -> Void = { _ in }) {
        self.list = list
        self.onCreated = onCreated
        _name = State(initialValue: list?.name ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name der Einkaufsliste", text: $name)
                        .focused($nameFocused)
                }
            }
            .navigationTitle("Einkaufsliste")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { nameFocused = list == nil }
            .vitaGuardsUnsavedChanges(tracking: name) { dismiss() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }

        var created: ShoppingList?
        if let list {
            list.update(name: trimmedName)
        } else {
            let newList = ShoppingList(name: trimmedName)
            modelContext.insert(newList)
            created = newList
        }

        if PersistenceErrorReporter.save(modelContext, operation: "Einkaufsliste speichern") {
            if let created { onCreated(created.id) }
            dismiss()
        }
    }
}
