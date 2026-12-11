import PasukiUI
import SwiftData
import SwiftUI

struct RecipeDetailView: View {
    @Environment(\.elyraAccentColor) private var accentColor
    @ScaledMetric(relativeTo: .headline) private var stepBadgeSize: CGFloat = 30
    @Environment(\.modelContext) var modelContext
    @Environment(\.dismiss) var dismiss
    @Query(sort: \ShoppingList.updatedAt, order: .reverse) private var shoppingLists: [ShoppingList]
    let recipe: Recipe
    let ingredients: [RecipeIngredient]
    let steps: [RecipeStep]
    @State private var cookingModePresented = false
    @State var confirmationMessage: String?
    @State private var portionsSheetPresented = false
    @State private var editorPresented = false
    @State private var deleteConfirmationPresented = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                AsyncImage(url: URL(string: recipe.imageURL)) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        placeholder
                    }
                }
                .frame(height: 230)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: VitaMetrics.cardRadius, style: .continuous))

                if !recipe.note.isEmpty {
                    Text(recipe.note)
                        .font(.body)
                        .padding(18)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .vitaCardBackground()
                }

                HStack(spacing: 10) {
                    statTile("\(recipe.servings)", "Portionen", systemImage: "person.2")
                    if recipe.prepMinutes > 0 {
                        statTile("\(recipe.prepMinutes) Min.", "Zeit", systemImage: "clock")
                    }
                    if recipe.caloriesPerServing > 0 {
                        statTile(
                            VitaFormat.number(recipe.caloriesPerServing),
                            "kcal pro Portion",
                            systemImage: "flame"
                        )
                    }
                }

                HStack(spacing: 12) {
                    Button { cookingModePresented = true } label: {
                        Label("Kochmodus", systemImage: "play.circle.fill")
                    }
                    .buttonStyle(.vitaProminent)
                    .tint(accentColor)
                    .frame(maxWidth: .infinity)
                    Button { portionsSheetPresented = true } label: {
                        Label("Gegessen", systemImage: "fork.knife")
                    }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
                }

                detailSection("Zutaten") {
                    ForEach(ingredients.sorted { $0.position < $1.position }) { ingredient in
                        Text(
                            [ingredient.amount, ingredient.unit, ingredient.name]
                                .filter { !$0.isEmpty }
                                .joined(separator: " ")
                        )
                        .padding(.vertical, 8)
                    }
                    Menu {
                        if shoppingLists.isEmpty {
                            Button("Neue Liste anlegen") { addIngredientsToNewList() }
                        } else {
                            ForEach(shoppingLists) { list in
                                Button(list.name) { addIngredients(to: list) }
                            }
                        }
                    } label: {
                        Label("Zur Einkaufsliste", systemImage: "cart.badge.plus")
                    }
                    .foregroundStyle(accentColor)
                    .padding(.top, 8)
                }

                detailSection("Zubereitung") {
                    ForEach(steps.sorted { $0.position < $1.position }) { step in
                        HStack(alignment: .top, spacing: 12) {
                            Text("\(step.position + 1)")
                                .font(.headline)
                                .frame(minWidth: stepBadgeSize, minHeight: stepBadgeSize)
                                .background(.gray.opacity(0.2), in: Circle())
                            Text(step.instruction)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 8)
                    }
                }
            }
            .padding(20)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(recipe.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Bearbeiten", systemImage: "pencil") { editorPresented = true }
                    Button(
                        recipe.isFavorite ? "Aus Favoriten entfernen" : "Zu Favoriten",
                        systemImage: recipe.isFavorite ? "heart.slash" : "heart"
                    ) { toggleFavorite() }
                    Button("Löschen", systemImage: "trash", role: .destructive) {
                        deleteConfirmationPresented = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Mehr")
            }
        }
        .sheet(isPresented: $portionsSheetPresented) {
            RecipePortionsSheet(recipeTitle: recipe.title) { logAsEaten(portions: $0) }
        }
        .sheet(isPresented: $editorPresented) {
            RecipeEditorView(recipe: recipe, ingredients: ingredients, steps: steps)
        }
        .confirmationDialog("Rezept löschen?", isPresented: $deleteConfirmationPresented, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) { deleteRecipe() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("\"\(recipe.title)\" wird dauerhaft entfernt.")
        }
        .fullScreenCover(isPresented: $cookingModePresented) {
            CookingModeView(recipe: recipe, ingredients: ingredients, steps: steps)
        }
        .alert("Rezept", isPresented: confirmationPresented) {
            Button("OK", role: .cancel) { confirmationMessage = nil }
        } message: {
            Text(confirmationMessage ?? "")
        }
    }

    private func statTile(_ value: String, _ title: String, systemImage: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: systemImage)
                .foregroundStyle(accentColor)
            Text(value).font(.headline)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .vitaCardBackground()
        .accessibilityElement(children: .combine)
    }

    private func detailSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 0, content: content)
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .vitaCardBackground()
        }
    }

    private var placeholder: some View {
        Image(systemName: "fork.knife")
            .font(.largeTitle.weight(.semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(VitaPalette.recipes.vitaSymbolFill)
    }

    private func addIngredientsToNewList() {
        let list = ShoppingList(name: "Rezeptzutaten")
        modelContext.insert(list)
        addIngredients(to: list)
    }

    private func addIngredients(to list: ShoppingList) {
        for ingredient in ingredients {
            let name = ingredient.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            let unit = ingredient.unit.isEmpty ? "Stück" : ingredient.unit
            let amount = NutritionNumberParser.parseQuantity(ingredient.amount) ?? 1
            ShoppingListEditing.add(name: name, quantity: amount, unit: unit, to: list.id, in: modelContext)
        }
        list.updatedAt = .now
        if PersistenceErrorReporter.save(modelContext, operation: "Rezeptzutaten zur Einkaufsliste hinzufügen") {
            confirmationMessage = "Die Zutaten wurden zur Liste „\(list.name)“ hinzugefügt."
        }
    }

    private var confirmationPresented: Binding<Bool> {
        Binding(get: { confirmationMessage != nil }, set: {
            if !$0 {
                confirmationMessage = nil
            }
        })
    }
}
