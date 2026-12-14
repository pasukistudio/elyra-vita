import SwiftData
import SwiftUI

// MARK: - ShoppingListEditorView

struct ShoppingListEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let list: ShoppingList?
    @State private var name: String
    @FocusState private var nameFocused: Bool

    init(list: ShoppingList? = nil) {
        self.list = list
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
            .navigationTitle(list == nil ? "Neue Einkaufsliste" : "Einkaufsliste")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { nameFocused = list == nil }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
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

        if let list {
            list.update(name: trimmedName)
        } else {
            modelContext.insert(ShoppingList(name: trimmedName))
        }

        if PersistenceErrorReporter.save(modelContext, operation: "Einkaufsliste speichern") {
            dismiss()
        }
    }
}
