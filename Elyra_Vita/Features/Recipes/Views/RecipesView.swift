import PasukiUI
import SwiftData
import SwiftUI

/// Der Tab „Rezepte“: Suche, Idee für heute Abend, Rezeptbücher und alle Rezepte.
struct RecipesView: View {
    @Query(sort: \Recipe.updatedAt, order: .reverse) private var recipes: [Recipe]
    @Query private var ingredients: [RecipeIngredient]
    @Query(sort: \RecipeBook.createdAt) private var books: [RecipeBook]
    @Query private var memberships: [RecipeBookMembership]
    @State private var showingEditor = false
    @State private var showingNewBook = false
    @State private var showingFilter = false
    @State private var details = RecipeDetailFilter()
    @State private var searchText = ""
    @State private var sort: RecipeSort = .recent
    /// So oft „Andere Idee“ getippt.
    @State private var skippedIdeas = 0
    @AppStorage("recipes.showsGrid") private var showsGrid = true
    @FocusState private var searchFocused: Bool
    @Namespace private var zoom
    /// Öffnet Profil und Einstellungen; der Knopf steht wie auf allen Tabs ganz rechts.
    var onProfile: (() -> Void)?

    private var filter: RecipeListFilter {
        RecipeListFilter(searchText: searchText, details: details, sort: sort)
    }

    private var isFiltering: Bool {
        details.isActive || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let visible = filter.recipes(from: recipes, ingredients: ingredients)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !recipes.isEmpty { searchField }
                if isFiltering {
                    results(visible)
                } else {
                    if !recipes.isEmpty { idea }
                    if !recipes.isEmpty || !books.isEmpty { bookShelf }
                    if recipes.isEmpty {
                        firstRecipe
                    } else {
                        RecipeSectionHeader(title: "Alle Rezepte", actionTitle: "Neues Rezept", identifier: "recipes.add") {
                            showingEditor = true
                        }
                        .padding(.top, 14)
                        .padding(.bottom, VitaSpacing.xxSmall)
                        RecipeResults(recipes: visible, collection: .all, showsGrid: showsGrid, namespace: zoom)
                    }
                }
            }
            .padding(.horizontal, VitaSpacing.page)
            .padding(.top, VitaSpacing.belowHeader)
            .padding(.bottom, VitaSpacing.xLarge)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        // Den Titel setzt der Tab (ContentView).
        .toolbar {
            if !recipes.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    RecipeViewMenu(sort: $sort, showsGrid: $showsGrid, activeFilters: details.activeCount) {
                        showingFilter = true
                    }
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            if let onProfile { ProfileToolbarItem(action: onProfile) }
        }
        .navigationDestination(for: RecipeRoute.self) { route in
            switch route {
            case let .recipe(id, _):
                RecipePage(id: id)
                    .navigationTransition(.zoom(sourceID: route, in: zoom))
            case let .collection(collection):
                RecipeCollectionView(collection: collection, namespace: zoom)
            }
        }
        .sheet(isPresented: $showingEditor) { RecipeEditorView() }
        .sheet(isPresented: $showingNewBook) { RecipeBookEditorView() }
        .sheet(isPresented: $showingFilter) {
            RecipeFilterSheet(filter: $details) { candidate in
                var preview = filter
                preview.details = candidate
                return preview.recipes(from: recipes, ingredients: ingredients).count
            }
        }
        .vitaPageBackground()
    }

    // MARK: - Suche

    /// Eigene Suchzeile statt `.searchable`: immer sichtbar, ohne erst herunterzuziehen.
    private var searchField: some View {
        HStack(spacing: VitaSpacing.small) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(VitaPalette.quietText)
                .accessibilityHidden(true)
            TextField("Rezept oder Zutat suchen", text: $searchText)
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .accessibilityIdentifier("recipes.search")
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(VitaPalette.quietText)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Suche löschen")
            }
        }
        .padding(.leading, VitaSpacing.large)
        .padding(.trailing, searchText.isEmpty ? VitaSpacing.large : 0)
        .frame(minHeight: 44)
        .background(VitaPalette.card, in: Capsule())
        .contentShape(Capsule())
        .onTapGesture { searchFocused = true }
    }

    @ViewBuilder
    private func results(_ visible: [Recipe]) -> some View {
        RecipeSectionHeader(
            title: RecipeText.recipes(visible.count),
            actionTitle: details.isActive ? "Filter zurücksetzen" : "Suche löschen",
            identifier: "recipes.resetFilters"
        ) {
            withAnimation(.snappy) {
                searchText = ""
                details.reset()
            }
        }
        .padding(.top, 14)
        .padding(.bottom, VitaSpacing.xxSmall)
        if visible.isEmpty {
            VitaEmptyState(
                title: "Keine passenden Rezepte",
                systemImage: "magnifyingglass",
                message: details.isActive ? "Ändere die Suche oder die Filter." : "Versuche es mit einem anderen Wort.",
                tint: VitaPalette.quietText
            ) {}
        } else {
            RecipeResults(recipes: visible, collection: .all, showsGrid: showsGrid, namespace: zoom)
        }
    }

    // MARK: - Idee

    @ViewBuilder
    private var idea: some View {
        let candidates = RecipeIdea.candidates(from: recipes, withIngredients: Set(ingredients.map(\.recipeID)))
        if let index = RecipeIdea.index(count: candidates.count, on: .now, skipped: skippedIdeas) {
            let recipe = candidates[index]
            let route = RecipeRoute.recipe(recipe.id, from: .idea)
            RecipeIdeaCard(recipe: recipe, route: route) {
                withAnimation(.snappy) { skippedIdeas += 1 }
            }
            .matchedTransitionSource(id: route, in: zoom)
            .padding(.top, VitaSpacing.cards)
        }
    }

    // MARK: - Rezeptbücher

    @ViewBuilder
    private var bookShelf: some View {
        let counts = Dictionary(grouping: memberships, by: \.bookID).mapValues { Set($0.map(\.recipeID)) }
        let known = Set(recipes.map(\.id))
        RecipeSectionHeader(title: "Rezeptbücher", actionTitle: "Neues Buch", identifier: "recipes.newBook") {
            showingNewBook = true
        }
        .padding(.top, 14)
        .padding(.bottom, VitaSpacing.xxSmall)
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                if !recipes.isEmpty {
                    NavigationLink(value: RecipeRoute.collection(.favorites)) {
                        RecipeBookCard(
                            name: "Favoriten", count: recipes.count(where: \.isFavorite), tone: .amber,
                            symbol: .system("star.fill")
                        )
                    }
                    .buttonStyle(.plain)
                }
                ForEach(Array(books.enumerated()), id: \.element.id) { index, book in
                    NavigationLink(value: RecipeRoute.collection(.book(book.id))) {
                        RecipeBookCard(
                            name: book.name, count: (counts[book.id] ?? []).intersection(known).count,
                            tone: RecipeBookCard.tone(at: index),
                            symbol: RecipeAppearance.bookSymbol(for: book.name), isShared: SharedRecipes.isShared(book.id)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, VitaSpacing.page)
        }
        .scrollIndicators(.hidden)
        .padding(.horizontal, -VitaSpacing.page)
        .accessibilityIdentifier("recipes.books")
    }

    // MARK: - Leerzustand

    /// Ohne Rezepte: eine leere Rezeptkarte mit dem Knopf für das erste.
    private var firstRecipe: some View {
        VStack(alignment: .leading, spacing: 0) {
            RecipeImageView(imageURL: "", appearance: RecipeAppearance(title: ""))
                .frame(height: 132)
            VStack(alignment: .leading, spacing: VitaSpacing.medium) {
                VStack(alignment: .leading, spacing: VitaSpacing.xxSmall) {
                    Text("Noch keine Rezepte").font(.title3.bold())
                    Text("Der Name genügt für den Anfang. Du kannst auch ein Rezept aus dem Internet übernehmen.")
                        .font(.subheadline)
                        .foregroundStyle(VitaPalette.quietText)
                }
                Button("Neues Rezept") { showingEditor = true }
                    .buttonStyle(.vitaProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier("recipes.add")
            }
            .padding(VitaSpacing.large)
        }
        .background(VitaPalette.card)
        .clipShape(RoundedRectangle(cornerRadius: VitaMetrics.cardRadius, style: .continuous))
        .padding(.top, books.isEmpty ? 0 : VitaSpacing.xLarge)
    }
}
