import SwiftData
import SwiftUI

/// Name eines Rezeptbuchs, neu oder zum Umbenennen.
struct RecipeBookEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    let book: RecipeBook?
    /// Meldet ein neu angelegtes Buch, z. B. damit der Rezept-Editor es gleich wählt.
    var onCreated: (RecipeBook) -> Void = { _ in }
    @State private var name: String

    init(book: RecipeBook? = nil, onCreated: @escaping (RecipeBook) -> Void = { _ in }) {
        self.book = book
        self.onCreated = onCreated
        _name = State(initialValue: book?.name ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name des Rezeptbuchs", text: $name)
                    .submitLabel(.done)
                    .onSubmit { if canSave { save() } }
                    .frame(minHeight: 32)
                    .listRowBackground(VitaPalette.card)
            }
            .vitaList()
            .navigationTitle(book == nil ? "Neues Buch" : "Buch umbenennen")
            .navigationBarTitleDisplayMode(.inline)
            .vitaGuardsUnsavedChanges(tracking: name) { dismiss() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") { save() }
                        .disabled(!canSave)
                }
            }
        }
        .presentationDetents([.height(190), .medium])
        .vitaSheetBackground()
    }

    private var canSave: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var created: RecipeBook?
        if let book {
            book.name = trimmedName
            book.updatedAt = .now
        } else {
            let new = RecipeBook(name: trimmedName)
            modelContext.insert(new)
            created = new
        }
        if PersistenceErrorReporter.save(modelContext, operation: "Rezeptbuch speichern") {
            if let created { onCreated(created) }
            dismiss()
        }
    }
}
