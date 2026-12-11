import PasukiUI
import SwiftData
import SwiftUI

struct RecipesView: View {
    @Environment(\.modelContext) var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Query(sort: \Recipe.updatedAt, order: .reverse) private var recipes: [Recipe]
    @Query var ingredients: [RecipeIngredient]
    @Query var steps: [RecipeStep]
    @Query(sort: \RecipeBook.createdAt) private var recipeBooks: [RecipeBook]
    @Query var memberships: [RecipeBookMembership]
    @State private var showingEditor = false
    @State private var showingFilterSheet = false
    @State private var showingBooksSheet = false
    @State private var editingRecipe: Recipe?
    @State var deletingRecipe: Recipe?
    @State private var ingredientFilter = ""
    @State private var matchAllIngredients = false
    @State private var maximumMinutes: Int?
    @State private var searchText = ""
    @State private var selectedBookID: UUID?
    @State private var sortOption: RecipeSort = .recent
    @Namespace private var recipeZoom
    /// Öffnet Profil und Einstellungen; der Knopf steht wie auf allen Tabs ganz rechts.
    var onProfile: (() -> Void)?

    private var filteredRecipes: [Recipe] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = query.isEmpty ? recipes : recipes.filter { recipe in
            recipe.title.localizedCaseInsensitiveContains(query) ||
                ingredients
                .filter { $0.recipeID == recipe.id }
                .contains { $0.name.localizedCaseInsensitiveContains(query) }
        }
        let sorted: [Recipe]
        switch sortOption {
        case .recent: sorted = matching.sorted { $0.updatedAt > $1.updatedAt }
        case .title: sorted = matching.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .time: sorted = matching.sorted { $0.prepMinutes < $1.prepMinutes }
        }
        return filteredByDetails(inSelectedBook(sorted))
    }

    private func inSelectedBook(_ candidates: [Recipe]) -> [Recipe] {
        guard let selectedBookID else { return candidates }
        let ids = Set(memberships.filter { $0.bookID == selectedBookID }.map(\.recipeID))
        return candidates.filter { ids.contains($0.id) }
    }

    private func filteredByDetails(_ candidates: [Recipe]) -> [Recipe] {
        let terms = ingredientFilter
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return candidates.filter { recipe in
            if let maximumMinutes, recipe.prepMinutes > maximumMinutes {
                return false
            }
            guard !terms.isEmpty else { return true }
            let names = ingredients.filter { $0.recipeID == recipe.id }.map { $0.name }
            let matches = terms.map { term in names.contains { $0.localizedCaseInsensitiveContains(term) } }
            return matchAllIngredients ? matches.allSatisfy { $0 } : matches.contains { $0 }
        }
    }

    var body: some View {
        Group {
            if filteredRecipes.isEmpty {
                VStack(spacing: 0) {
                    filterBar
                    emptyState
                }
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        filterBar
                        recipeGrid
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
        // Titel und Umschalter setzt der Tab „Essen“.
        .searchable(text: $searchText, prompt: "Rezepte oder Zutaten suchen")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Sortieren", selection: $sortOption) {
                        ForEach(RecipeSort.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    Button("Filter", systemImage: "line.3.horizontal.decrease.circle") {
                        showingFilterSheet = true
                    }
                    Button("Rezeptbücher", systemImage: "books.vertical") {
                        showingBooksSheet = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Sortieren und filtern")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingEditor = true } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Neues Rezept")
            }
            if let onProfile {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ProfileToolbarItem(action: onProfile)
            }
        }
        .sheet(isPresented: $showingEditor) { RecipeEditorView() }
        .sheet(isPresented: $showingFilterSheet) {
            RecipeFilterSheet(
                ingredientFilter: $ingredientFilter,
                matchAllIngredients: $matchAllIngredients,
                maximumMinutes: $maximumMinutes
            )
        }
        .sheet(isPresented: $showingBooksSheet) { RecipeBooksView() }
        .sheet(item: $editingRecipe) { recipe in
            RecipeEditorView(
                recipe: recipe,
                ingredients: ingredients.filter { $0.recipeID == recipe.id },
                steps: steps.filter { $0.recipeID == recipe.id }
            )
        }
        .confirmationDialog(
            "Rezept löschen?",
            isPresented: deletingPresented,
            titleVisibility: .visible,
            presenting: deletingRecipe
        ) { recipe in
            Button("Löschen", role: .destructive) { delete(recipe) }
            Button("Abbrechen", role: .cancel) { deletingRecipe = nil }
        } message: { recipe in
            Text("\"\(recipe.title)\" wird dauerhaft entfernt.")
        }
        .appBackground()
    }

    private var recipeGrid: some View {
        // Bei sehr großer Schrift eine Spalte, sonst brechen Titel und Werte ziffernweise um.
        let columnCount = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: VitaSpacing.medium), count: columnCount),
            spacing: VitaSpacing.medium
        ) {
            ForEach(filteredRecipes) { recipe in
                NavigationLink {
                    RecipeDetailView(
                        recipe: recipe,
                        ingredients: ingredients.filter { $0.recipeID == recipe.id },
                        steps: steps.filter { $0.recipeID == recipe.id }
                    )
                    .navigationTransition(.zoom(sourceID: recipe.id, in: recipeZoom))
                } label: {
                    RecipeCardView(recipe: recipe)
                        .matchedTransitionSource(id: recipe.id, in: recipeZoom)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(
                        recipe.isFavorite ? "Aus Favoriten entfernen" : "Zu Favoriten",
                        systemImage: recipe.isFavorite ? "heart.slash" : "heart"
                    ) { toggleFavorite(recipe) }
                    Button("Bearbeiten", systemImage: "pencil") { editingRecipe = recipe }
                    Button(
                        "Löschen",
                        systemImage: "trash",
                        role: .destructive
                    ) { deletingRecipe = recipe }
                }
            }
        }
        .padding(.horizontal, VitaSpacing.page)
        .padding(.top, VitaSpacing.xxSmall)
        .padding(.bottom, VitaSpacing.xLarge)
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Button { selectedBookID = nil } label: {
                    chipLabel("Alle", systemImage: "books.vertical", selected: selectedBookID == nil)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selectedBookID == nil ? .isSelected : [])
                ForEach(recipeBooks) { book in
                    bookButton(book)
                }
                Button { showingBooksSheet = true } label: {
                    Image(systemName: "plus")
                        .frame(width: 36, height: 36)
                        .background(Color.secondary.opacity(0.12), in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Rezeptbuch anlegen")
            }
            .padding(.horizontal, VitaSpacing.page)
            .padding(.top, VitaSpacing.belowHeader)
            .padding(.bottom, VitaSpacing.small)
        }
    }

    private func bookButton(_ book: RecipeBook) -> some View {
        Button { selectedBookID = selectedBookID == book.id ? nil : book.id } label: {
            chipLabel(book.name, systemImage: "book", selected: selectedBookID == book.id)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selectedBookID == book.id ? .isSelected : [])
        .contextMenu {
            NavigationLink {
                RecipeBookDetailView(book: book)
            } label: {
                Label("Rezeptbuch öffnen", systemImage: "book")
            }
        }
    }

    private func chipLabel(_ title: String, systemImage: String, selected: Bool) -> some View {
        VitaChip(title: title, systemImage: systemImage, isSelected: selected)
            .frame(minHeight: 44)
    }

    private var emptyState: some View {
        VitaEmptyState(
            title: recipes.isEmpty ? "Noch keine Rezepte" : "Keine passenden Rezepte",
            systemImage: "fork.knife",
            message: "Speichere deine Lieblingsrezepte mit Zutaten und Zubereitung.",
            tint: VitaPalette.recipes
        ) {
            if recipes.isEmpty {
                Button("Rezept anlegen") { showingEditor = true }.buttonStyle(.vitaProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
