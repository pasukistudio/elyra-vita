import PasukiUI
import SwiftData
import SwiftUI

struct RecipeBookDetailView: View {
    @Query(sort: \Recipe.updatedAt, order: .reverse) private var recipes: [Recipe]
    @Query private var memberships: [RecipeBookMembership]
    @Query private var ingredients: [RecipeIngredient]
    @Query private var steps: [RecipeStep]
    let book: RecipeBook
    @ScaledMetric(relativeTo: .headline) private var thumbnailSize: CGFloat = 68

    private var bookRecipes: [Recipe] {
        let ids = Set(memberships.filter { $0.bookID == book.id }.map(\.recipeID))
        return recipes.filter { ids.contains($0.id) }
    }

    var body: some View {
        Group {
            if bookRecipes.isEmpty {
                ContentUnavailableView(
                    "Noch keine Rezepte",
                    systemImage: "book",
                    description: Text("Füge Rezepte über den Rezepteditor zu diesem Buch hinzu.")
                )
            } else {
                List(bookRecipes) { recipe in
                    NavigationLink {
                        RecipeDetailView(
                            recipe: recipe,
                            ingredients: ingredients.filter { $0.recipeID == recipe.id },
                            steps: steps.filter { $0.recipeID == recipe.id }
                        )
                    } label: {
                        bookRecipeRow(recipe)
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle(book.name)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if SharedRecipes.isShared(book.id) {
                ToolbarItem(placement: .primaryAction) {
                    Image(systemName: "person.2.fill")
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Geteilt mit deinem Haushalt")
                }
            }
        }
        .vitaPageBackground()
    }

    private func bookRecipeRow(_ recipe: Recipe) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "fork.knife")
                .foregroundStyle(VitaPalette.recipes)
                .font(.title2)
                .frame(width: min(thumbnailSize, 110), height: min(thumbnailSize, 110))
                .background(VitaPalette.recipes.opacity(0.12), in: RoundedRectangle(cornerRadius: VitaMetrics.innerRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text(recipe.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                HStack(spacing: 12) {
                    Label("\(recipe.servings)", systemImage: "person.2")
                    if recipe.prepMinutes > 0 {
                        Label("\(recipe.prepMinutes) Min.", systemImage: "clock")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 6)
    }
}
