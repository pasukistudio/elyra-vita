import SwiftData
import SwiftUI

struct RecipeBooksView: View {
    @Environment(\.elyraAccentColor) private var accentColor
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \RecipeBook.createdAt) private var books: [RecipeBook]
    @Query private var memberships: [RecipeBookMembership]
    @State private var showingEditor = false
    @State private var editingBook: RecipeBook?
    @State private var deletingBook: RecipeBook?
    @State private var sharingRequest: RecipeBookShareRequest?

    var body: some View {
        NavigationStack {
            List {
                if books.isEmpty {
                    ContentUnavailableView(
                        "Noch keine Rezeptbücher",
                        systemImage: "books.vertical",
                        description: Text("Lege ein Rezeptbuch an, um deine Rezepte zu organisieren.")
                    )
                } else {
                    ForEach(books) { book in
                        HStack {
                            Label(book.name, systemImage: "book")
                            SharedRecipeBookBadge(bookID: book.id)
                            Spacer()
                            Text("\(memberships.filter { $0.bookID == book.id }.count)")
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { editingBook = book }
                        .swipeActions {
                            // Ohne Rolle: Sie nähme die Zeile schon vor der Rückfrage heraus, und die Liste stürzt ab.
                            Button("Löschen") { deletingBook = book }
                                .tint(.red)
                            Button("Bearbeiten") { editingBook = book }
                                .tint(accentColor)
                        }
                        .swipeActions(edge: .leading) {
                            if SharedRecipes.canShare, !SharedRecipes.isShared(book.id) {
                                Button("Teilen", systemImage: "person.2") { share(book) }
                                    .tint(.blue)
                            }
                        }
                        .contextMenu {
                            if SharedRecipes.canShare, !SharedRecipes.isShared(book.id) {
                                Button("Im Haushalt teilen", systemImage: "person.2") { share(book) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Rezeptbücher")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fertig") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button { showingEditor = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Rezeptbuch anlegen")
                }
            }
            .sheet(isPresented: $showingEditor) { RecipeBookEditorView() }
            .sheet(item: $editingBook) { RecipeBookEditorView(book: $0) }
            .vitaDeleteConfirmation("Rezeptbuch löschen?", item: $deletingBook, style: .alert) { book in
                Text("\"\(book.name)\" wird gelöscht. Die Rezepte bleiben erhalten."
                    + SharedRecipes.deletionNote(for: book.id, kind: "Das Buch"))
            } delete: { book in
                delete(book)
            }
            .recipeBookShareDialog(request: $sharingRequest)
        }
    }

    private func share(_ book: RecipeBook) {
        sharingRequest = RecipeBookShareRequest(
            id: book.id, name: book.name,
            recipeCount: memberships.filter { $0.bookID == book.id }.count,
            alsoElsewhere: RecipeBookScopes.recipesAlsoElsewhere(book: book.id, memberships: memberships)
        )
    }

    private func delete(_ book: RecipeBook) {
        memberships.filter { $0.bookID == book.id }.forEach(modelContext.delete)
        modelContext.delete(book)
        if PersistenceErrorReporter.save(modelContext, operation: "Rezeptbuch löschen") {
            deletingBook = nil
        }
    }
}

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
            Form { TextField("Name des Rezeptbuchs", text: $name) }
                .navigationTitle("Rezeptbuch")
                .navigationBarTitleDisplayMode(.inline)
                .vitaGuardsUnsavedChanges(tracking: name) { dismiss() }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Speichern") { save() }
                            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
        }
        .presentationDetents([.height(190)])
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let book {
            book.name = trimmedName
            book.updatedAt = .now
        } else {
            let created = RecipeBook(name: trimmedName)
            modelContext.insert(created)
            if PersistenceErrorReporter.save(modelContext, operation: "Rezeptbuch speichern") {
                onCreated(created)
                dismiss()
            }
            return
        }
        if PersistenceErrorReporter.save(modelContext, operation: "Rezeptbuch speichern") {
            dismiss()
        }
    }
}
