import SwiftData
import SwiftUI

// MARK: - RecipeResults

/// Rezepte als Raster oder Liste, auf der Übersicht und in jedem Buch gleich.
struct RecipeResults: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let recipes: [Recipe]
    let collection: RecipeCollection
    let showsGrid: Bool
    let namespace: Namespace.ID
    @State private var editingRecipe: Recipe?
    @State private var deletingRecipe: Recipe?

    var body: some View {
        Group {
            if showsGrid { grid } else { list }
        }
        .sheet(item: $editingRecipe) { RecipeEditorSheet(recipe: $0) }
        .vitaDeleteConfirmation("Rezept löschen?", item: $deletingRecipe) { recipe in
            Text("\"\(recipe.title)\" wird dauerhaft entfernt."
                + SharedRecipes.deletionNote(for: recipe.id, kind: "Das Rezept"))
        } delete: { recipe in
            RecipeStore.delete(recipe, in: modelContext)
        }
    }

    private var grid: some View {
        // Bei sehr großer Schrift eine Spalte, sonst brechen Titel und Werte ziffernweise um.
        let columnCount = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(), spacing: VitaSpacing.medium, alignment: .top), count: columnCount
            ),
            spacing: VitaSpacing.medium
        ) {
            ForEach(recipes) { recipe in
                link(recipe) { RecipeCardView(recipe: recipe) }
            }
        }
    }

    private var list: some View {
        LazyVStack(spacing: 0) {
            ForEach(recipes) { recipe in
                link(recipe) { RecipeRowView(recipe: recipe) }
                if recipe.id != recipes.last?.id {
                    Divider().padding(.leading, VitaSpacing.page + 60)
                }
            }
        }
        .padding(.vertical, VitaSpacing.xxSmall)
        .vitaCardBackground()
    }

    private func link(_ recipe: Recipe, @ViewBuilder label: () -> some View) -> some View {
        let route = RecipeRoute.recipe(recipe.id, from: .list(collection))
        return NavigationLink(value: route) {
            label().matchedTransitionSource(id: route, in: namespace)
        }
        .buttonStyle(.plain)
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: VitaMetrics.cardRadius, style: .continuous))
        .contextMenu {
            Button(
                recipe.isFavorite ? "Aus Favoriten entfernen" : "Zu Favoriten",
                systemImage: recipe.isFavorite ? "star.slash" : "star"
            ) { RecipeStore.toggleFavorite(recipe, in: modelContext) }
            Button("Bearbeiten", systemImage: "pencil") { editingRecipe = recipe }
            Button("Löschen", systemImage: "trash", role: .destructive) { deletingRecipe = recipe }
        }
    }
}

/// Lädt Zutaten und Schritte eines Rezepts erst zum Bearbeiten.
struct RecipeEditorSheet: View {
    let recipe: Recipe
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        let id = recipe.id
        RecipeEditorView(
            recipe: recipe,
            ingredients: (try? modelContext.fetch(
                FetchDescriptor<RecipeIngredient>(predicate: #Predicate { $0.recipeID == id })
            )) ?? [],
            steps: (try? modelContext.fetch(
                FetchDescriptor<RecipeStep>(predicate: #Predicate { $0.recipeID == id })
            )) ?? []
        )
    }
}

// MARK: - RecipeViewMenu

/// Sortierung, Ansicht und Filter in einem Menü oben rechts.
struct RecipeViewMenu: View {
    @Binding var sort: RecipeSort
    @Binding var showsGrid: Bool
    let activeFilters: Int
    let onFilter: () -> Void

    var body: some View {
        Menu {
            Button(
                activeFilters > 0 ? "Filter ändern (\(activeFilters))" : "Filtern …",
                systemImage: "line.3.horizontal.decrease", action: onFilter
            )
            .accessibilityIdentifier("recipes.filter")
            Picker("Sortieren", selection: $sort) {
                ForEach(RecipeSort.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
            Picker("Ansicht", selection: $showsGrid) {
                Label("Große Bilder", systemImage: "square.grid.2x2").tag(true)
                Label("Liste", systemImage: "list.bullet").tag(false)
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
        }
        .accessibilityLabel("Sortieren und filtern")
        .accessibilityValue(activeFilters > 0 ? "\(activeFilters) Filter aktiv" : sort.title)
        .accessibilityIdentifier("recipes.view")
    }
}

// MARK: - RecipeSectionHeader

/// Überschrift mit dem passenden Knopf in Worten daneben.
struct RecipeSectionHeader: View {
    let title: String
    let actionTitle: String
    let identifier: String
    let action: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                VitaListTitle(title: title).fixedSize()
                Spacer(minLength: VitaSpacing.small)
                button.fixedSize()
            }
            VStack(alignment: .leading, spacing: 0) {
                VitaListTitle(title: title)
                button
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var button: some View {
        Button(action: action) {
            Text(actionTitle)
                .multilineTextAlignment(.leading)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier(identifier)
    }
}
