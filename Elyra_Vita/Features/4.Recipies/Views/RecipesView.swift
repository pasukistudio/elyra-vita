import PasukiUI
import SwiftData
import SwiftUI

struct RecipesView: View {
    @Environment(\.modelContext) var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.elyraAccentColor) private var accentColor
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
    @State private var detailFilter = RecipeDetailFilter()
    @State private var searchText = ""
    @State private var collection: RecipeCollection = .all
    @State private var sortOption: RecipeSort = .recent
    @AppStorage("recipes.showsGrid") private var showsGrid = true
    @FocusState private var searchFocused: Bool
    @Namespace private var recipeZoom
    /// Öffnet Profil und Einstellungen; der Knopf steht wie auf allen Tabs ganz rechts.
    var onProfile: (() -> Void)?

    private var listFilter: RecipeListFilter {
        RecipeListFilter(searchText: searchText, collection: collection, details: detailFilter, sort: sortOption)
    }

    private var filterItems: [RecipeListFilter.Item] {
        let namesByRecipe = Dictionary(grouping: ingredients, by: \.recipeID).mapValues { $0.map(\.name) }
        return recipes.map { recipe in
            RecipeListFilter.Item(
                id: recipe.id,
                title: recipe.title,
                prepMinutes: recipe.prepMinutes,
                calories: recipe.caloriesPerServing,
                isFavorite: recipe.isFavorite,
                updatedAt: recipe.updatedAt,
                ingredientNames: namesByRecipe[recipe.id] ?? []
            )
        }
    }

    private func bookRecipeIDs(for collection: RecipeCollection) -> Set<UUID> {
        guard case let .book(bookID) = collection else { return [] }
        return Set(memberships.filter { $0.bookID == bookID }.map(\.recipeID))
    }

    private var filteredRecipes: [Recipe] {
        let byID = Dictionary(recipes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return listFilter
            .apply(to: filterItems, bookRecipeIDs: bookRecipeIDs(for: collection))
            .compactMap { byID[$0] }
    }

    private var isFiltering: Bool {
        collection != .all || detailFilter.isActive
            || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let visible = filteredRecipes
        ScrollView {
            VStack(alignment: .leading, spacing: VitaSpacing.medium) {
                if !recipes.isEmpty {
                    searchField
                    collectionChips
                    controlRow
                }
                if visible.isEmpty {
                    emptyState
                        .padding(.top, VitaSpacing.xLarge)
                } else if showsGrid {
                    recipeGrid(visible)
                } else {
                    recipeList(visible)
                }
            }
            .padding(.top, VitaSpacing.belowHeader)
            .padding(.bottom, VitaSpacing.xLarge)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        // Titel und Umschalter setzt der Tab „Essen“.
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingEditor = true } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Neues Rezept")
                .accessibilityIdentifier("recipes.add")
            }
            if let onProfile {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ProfileToolbarItem(action: onProfile)
            }
        }
        .onChange(of: recipeBooks.map(\.id)) { _, ids in
            // Gelöschtes Buch als Auswahl fällt auf „Alle“ zurück.
            if case let .book(id) = collection, !ids.contains(id) { collection = .all }
        }
        .sheet(isPresented: $showingEditor) { RecipeEditorView() }
        .sheet(isPresented: $showingFilterSheet) {
            RecipeFilterSheet(filter: $detailFilter, matchingCount: { filter in
                var preview = listFilter
                preview.details = filter
                return countMatching(preview)
            })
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

    /// Trefferzahl für die Vorschau im Filter-Sheet („12 Rezepte anzeigen“).
    private func countMatching(_ filter: RecipeListFilter) -> Int {
        filter.apply(to: filterItems, bookRecipeIDs: bookRecipeIDs(for: filter.collection)).count
    }

    // MARK: - Suche und Auswahl

    /// Eigene Suchzeile statt `.searchable`: immer sichtbar, ohne erst herunterzuziehen.
    private var searchField: some View {
        HStack(spacing: VitaSpacing.small) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Rezepte oder Zutaten suchen", text: $searchText)
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .accessibilityIdentifier("recipes.search")
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 32, minHeight: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Suche löschen")
            }
        }
        .padding(.horizontal, VitaSpacing.medium)
        .padding(.vertical, VitaSpacing.xSmall)
        .frame(minHeight: 44)
        .background(VitaPalette.card, in: Capsule())
        .contentShape(Capsule())
        .onTapGesture { searchFocused = true }
        .padding(.horizontal, VitaSpacing.page)
    }

    private var collectionChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: VitaSpacing.small) {
                collectionChip("Alle", systemImage: nil, value: .all)
                collectionChip("Favoriten", systemImage: "star.fill", value: .favorites)
                ForEach(recipeBooks) { book in
                    collectionChip(book.name, systemImage: "book", value: .book(book.id))
                        .contextMenu {
                            NavigationLink {
                                RecipeBookDetailView(book: book)
                            } label: {
                                Label("Rezeptbuch öffnen", systemImage: "book")
                            }
                        }
                }
                Button { showingBooksSheet = true } label: {
                    VitaChip(title: "Bücher", systemImage: "books.vertical", isSelected: false)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Rezeptbücher verwalten")
                .accessibilityIdentifier("recipes.books")
            }
            .padding(.horizontal, VitaSpacing.page)
        }
        .scrollClipDisabled()
    }

    private func collectionChip(_ title: String, systemImage: String?, value: RecipeCollection) -> some View {
        let selected = collection == value
        return Button {
            withAnimation(.snappy) { collection = selected && value != .all ? .all : value }
        } label: {
            VitaChip(title: title, systemImage: systemImage, isSelected: selected)
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Sortierung, Filter und Ansicht; bei großer Schrift untereinander.
    private var controlRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: VitaSpacing.medium) {
                sortMenu
                Spacer(minLength: VitaSpacing.small)
                filterButton
                layoutPicker
            }
            VStack(alignment: .leading, spacing: VitaSpacing.small) {
                sortMenu
                filterButton
                layoutPicker
            }
        }
        .font(.subheadline)
        .lineLimit(1)
        .padding(.horizontal, VitaSpacing.page)
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sortieren", selection: $sortOption) {
                ForEach(RecipeSort.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
        } label: {
            Label(sortOption.shortTitle, systemImage: "arrow.up.arrow.down")
                .frame(minHeight: 44)
        }
        .accessibilityLabel("Sortierung: \(sortOption.title)")
        .accessibilityIdentifier("recipes.sort")
    }

    private var filterButton: some View {
        Button { showingFilterSheet = true } label: {
            Label(
                detailFilter.isActive ? "Filter (\(detailFilter.activeCount))" : "Filter",
                systemImage: detailFilter.isActive
                    ? "line.3.horizontal.decrease.circle.fill"
                    : "line.3.horizontal.decrease"
            )
            .frame(minHeight: 44)
        }
        .accessibilityIdentifier("recipes.filter")
    }

    private var layoutPicker: some View {
        Picker("Ansicht", selection: $showsGrid) {
            Label("Raster", systemImage: "square.grid.2x2").labelStyle(.iconOnly).tag(true)
            Label("Liste", systemImage: "list.bullet").labelStyle(.iconOnly).tag(false)
        }
        .pickerStyle(.segmented)
        .fixedSize()
        .accessibilityIdentifier("recipes.layout")
    }

    // MARK: - Raster und Liste

    private func recipeGrid(_ visible: [Recipe]) -> some View {
        // Bei sehr großer Schrift eine Spalte, sonst brechen Titel und Werte ziffernweise um.
        let columnCount = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: VitaSpacing.medium), count: columnCount),
            spacing: VitaSpacing.medium
        ) {
            ForEach(visible) { recipe in
                recipeLink(recipe) {
                    RecipeCardView(recipe: recipe)
                }
            }
        }
        .padding(.horizontal, VitaSpacing.page)
    }

    private func recipeList(_ visible: [Recipe]) -> some View {
        VStack(spacing: 0) {
            ForEach(visible) { recipe in
                recipeLink(recipe) {
                    RecipeRowView(recipe: recipe)
                }
                if recipe.id != visible.last?.id {
                    Divider().padding(.leading, VitaSpacing.page + 52)
                }
            }
        }
        .vitaCardBackground()
        .padding(.horizontal, VitaSpacing.page)
    }

    private func recipeLink(_ recipe: Recipe, @ViewBuilder label: () -> some View) -> some View {
        NavigationLink {
            RecipeDetailView(
                recipe: recipe,
                ingredients: ingredients.filter { $0.recipeID == recipe.id },
                steps: steps.filter { $0.recipeID == recipe.id }
            )
            .navigationTransition(.zoom(sourceID: recipe.id, in: recipeZoom))
        } label: {
            label()
                .matchedTransitionSource(id: recipe.id, in: recipeZoom)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(
                recipe.isFavorite ? "Aus Favoriten entfernen" : "Zu Favoriten",
                systemImage: recipe.isFavorite ? "star.slash" : "star"
            ) { toggleFavorite(recipe) }
            Button("Bearbeiten", systemImage: "pencil") { editingRecipe = recipe }
            Button("Löschen", systemImage: "trash", role: .destructive) { deletingRecipe = recipe }
        }
    }

    // MARK: - Leerzustand

    @ViewBuilder
    private var emptyState: some View {
        if recipes.isEmpty {
            VitaEmptyState(
                title: "Noch keine Rezepte",
                systemImage: "fork.knife",
                message: "Speichere deine Lieblingsrezepte mit Zutaten und Zubereitung.",
                tint: VitaPalette.recipes
            ) {
                Button("Rezept anlegen") { showingEditor = true }.buttonStyle(.vitaProminent)
            }
        } else {
            VitaEmptyState(
                title: "Keine passenden Rezepte",
                systemImage: "magnifyingglass",
                message: "Ändere Suche, Rezeptbuch oder Filter.",
                tint: VitaPalette.recipes
            ) {
                if isFiltering {
                    Button("Alles zurücksetzen") {
                        withAnimation(.snappy) {
                            searchText = ""
                            collection = .all
                            detailFilter.reset()
                        }
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("recipes.resetFilters")
                }
            }
        }
    }
}
