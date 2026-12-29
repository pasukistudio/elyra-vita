import SwiftData
import SwiftUI

/// Ein Rezeptbuch oder die Favoriten als eigene Seite. Umbenennen, Teilen und
/// Löschen eines Buchs stehen im Menü oben rechts.
struct RecipeCollectionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Recipe.updatedAt, order: .reverse) private var recipes: [Recipe]
    @Query private var ingredients: [RecipeIngredient]
    @Query private var books: [RecipeBook]
    @Query private var memberships: [RecipeBookMembership]
    /// Teilen ersetzt das Buch durch ein neues; die Seite folgt ihm.
    @State private var collection: RecipeCollection
    let namespace: Namespace.ID
    @State private var details = RecipeDetailFilter()
    @State private var sort: RecipeSort = .recent
    @AppStorage("recipes.showsGrid") private var showsGrid = true
    @State private var showingFilter = false
    @State private var showingNewRecipe = false
    @State private var editingBook: RecipeBook?
    @State private var deletingBook: RecipeBook?
    @State private var sharingRequest: RecipeBookShareRequest?

    init(collection: RecipeCollection, namespace: Namespace.ID) {
        _collection = State(initialValue: collection)
        self.namespace = namespace
    }

    private var book: RecipeBook? {
        guard case let .book(id) = collection else { return nil }
        return books.first { $0.id == id }
    }

    private var bookRecipeIDs: Set<UUID> {
        guard case let .book(id) = collection else { return [] }
        return Set(memberships.filter { $0.bookID == id }.map(\.recipeID))
    }

    private var filter: RecipeListFilter {
        RecipeListFilter(collection: collection, details: details, sort: sort)
    }

    var body: some View {
        let visible = filter.recipes(from: recipes, ingredients: ingredients, bookRecipeIDs: bookRecipeIDs)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if details.isActive {
                    RecipeSectionHeader(
                        title: RecipeText.recipes(visible.count), actionTitle: "Filter zurücksetzen",
                        identifier: "recipes.resetFilters"
                    ) {
                        withAnimation(.snappy) { details.reset() }
                    }
                    .padding(.bottom, VitaSpacing.xxSmall)
                }
                RecipeResults(recipes: visible, collection: collection, showsGrid: showsGrid, namespace: namespace)
            }
            .padding(VitaSpacing.page)
        }
        .overlay { if visible.isEmpty, !details.isActive { emptyState } }
        .navigationTitle(collection == .favorites ? "Favoriten" : book?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !visible.isEmpty || details.isActive {
                ToolbarItem(placement: .topBarTrailing) {
                    RecipeViewMenu(sort: $sort, showsGrid: $showsGrid, activeFilters: details.activeCount) {
                        showingFilter = true
                    }
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            if let book {
                ToolbarItem(placement: .topBarTrailing) { menu(book) }
            }
        }
        .sheet(isPresented: $showingNewRecipe) { RecipeEditorView(defaultBookID: book?.id) }
        .sheet(item: $editingBook) { RecipeBookEditorView(book: $0) }
        .sheet(isPresented: $showingFilter) {
            RecipeFilterSheet(filter: $details) { candidate in
                var preview = filter
                preview.details = candidate
                return preview.recipes(from: recipes, ingredients: ingredients, bookRecipeIDs: bookRecipeIDs).count
            }
        }
        .vitaDeleteConfirmation("Rezeptbuch löschen?", item: $deletingBook, style: .alert) { book in
            Text("\"\(book.name)\" wird gelöscht. Die Rezepte bleiben erhalten."
                + SharedRecipes.deletionNote(for: book.id, kind: "Das Buch"))
        } delete: { book in
            dismiss()
            RecipeStore.delete(book, in: modelContext)
        }
        .recipeBookShareDialog(request: $sharingRequest) { collection = .book($0) }
        .vitaPageBackground()
    }

    private func menu(_ book: RecipeBook) -> some View {
        Menu {
            if SharedRecipes.isShared(book.id) {
                Section("Geteilt mit deinem Haushalt") { actions(book) }
            } else {
                actions(book)
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("Buch bearbeiten")
        .accessibilityIdentifier("recipeBook.menu")
    }

    @ViewBuilder
    private func actions(_ book: RecipeBook) -> some View {
        Button("Neues Rezept in diesem Buch", systemImage: "plus") { showingNewRecipe = true }
        Button("Umbenennen", systemImage: "pencil") { editingBook = book }
        if SharedRecipes.canShare, !SharedRecipes.isShared(book.id) {
            Button("Im Haushalt teilen", systemImage: "person.2") { share(book) }
        }
        Button("Buch löschen", systemImage: "trash", role: .destructive) { deletingBook = book }
    }

    @ViewBuilder
    private var emptyState: some View {
        if collection == .favorites {
            VitaEmptyState(
                title: "Noch keine Favoriten", systemImage: "star.fill",
                message: "Öffne ein Rezept und tippe oben auf den Stern.", tint: VitaTone.amber.text
            ) {}
        } else if book != nil {
            VitaEmptyState(
                title: "Noch keine Rezepte", systemImage: "book.closed.fill",
                message: "Öffne ein Rezept und wähle dieses Buch im Menü oben rechts, oder lege hier ein neues an.",
                tint: VitaTone.food.text
            ) {
                Button("Neues Rezept") { showingNewRecipe = true }.buttonStyle(.vitaProminent)
            }
        } else {
            VitaEmptyState(
                title: "Dieses Buch gibt es nicht mehr", systemImage: "book.closed.fill",
                message: "Es wurde gelöscht oder nicht mehr mit dir geteilt.", tint: VitaPalette.quietText
            ) {}
        }
    }

    private func share(_ book: RecipeBook) {
        sharingRequest = RecipeBookShareRequest(
            id: book.id, name: book.name,
            recipeCount: bookRecipeIDs.count,
            alsoElsewhere: RecipeBookScopes.recipesAlsoElsewhere(book: book.id, memberships: memberships)
        )
    }
}
