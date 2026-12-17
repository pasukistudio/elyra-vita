import SwiftData
import SwiftUI

// MARK: - CustomFoodsView

/// Verwaltung der persönlichen Lebensmittel außerhalb des Tageslogbuchs.
struct CustomFoodsView: View {
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \CustomFood.name)
    private var customFoods: [CustomFood]

    @Query(sort: \FavoriteFood.updatedAt, order: .reverse)
    private var favoriteFoods: [FavoriteFood]

    @Environment(\.elyraAccentColor) private var accentColor

    @State private var searchText = ""
    @State private var addingFood = false
    @State private var editingFood: CustomFood?
    @State private var deletingFood: CustomFood?
    @State private var errorMessage: String?

    private var filteredFoods: [CustomFood] {
        FoodSearch.ranked(customFoods, query: searchText, name: \.name, brand: \.brand)
    }

    var body: some View {
        List {
            if filteredFoods.isEmpty {
                ContentUnavailableView(
                    searchText.isEmpty ? "Noch keine eigenen Lebensmittel" : "Keine Treffer",
                    systemImage: searchText.isEmpty ? "fork.knife.circle" : "magnifyingglass",
                    description: Text(
                        searchText.isEmpty
                            ? "Lege dein erstes eigenes Lebensmittel an."
                            : "Versuche es mit einem anderen Suchbegriff."
                    )
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(filteredFoods) { food in
                    customFoodRow(food)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Meine Lebensmittel")
        .searchable(text: $searchText, prompt: "Lebensmittel suchen")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    addingFood = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Eigenes Lebensmittel anlegen")
            }
        }
        .vitaDeleteConfirmation("Eigenes Lebensmittel löschen?", item: $deletingFood) { food in
            Text(food.name)
        } delete: { _ in
            deleteFood()
        }
        .vitaMessageAlert("Lebensmittel konnte nicht gelöscht werden", message: $errorMessage, fallback: "Unbekannter Speicherfehler.")
        .sheet(isPresented: $addingFood) {
            AddCustomFoodView()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $editingFood) { food in
            AddCustomFoodView(foodToEdit: food)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    private func customFoodRow(_ food: CustomFood) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "fork.knife.circle.fill")
                .foregroundStyle(accentColor)
                .font(.title3)

            VStack(alignment: .leading, spacing: 3) {
                Text(food.name)
                    .font(.body.weight(.semibold))
                Text(
                    food.brand.isEmpty
                        ? "\(VitaFormat.kcal(food.caloriesPer100)) / 100 "
                        + food.unit
                        : food.brand
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            Menu {
                Button("Bearbeiten", systemImage: "pencil") {
                    editingFood = food
                }
                Button(
                    isFavorite(food) ? "Aus Favoriten entfernen" : "Als Favorit markieren",
                    systemImage: isFavorite(food) ? "star.slash" : "star"
                ) {
                    toggleFavorite(food)
                }
                Button("Löschen", systemImage: "trash", role: .destructive) {
                    deletingFood = food
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .accessibilityLabel("Aktionen für \(food.name)")
        }
        .padding(.vertical, 4)
    }

    private func toggleFavorite(_ food: CustomFood) {
        let nutritionFood = food.nutritionFood

        if let favorite = favoriteFoods.first(where: { $0.id == nutritionFood.id }) {
            modelContext.delete(favorite)
        } else {
            modelContext.insert(FavoriteFood(food: nutritionFood))
        }

        PersistenceErrorReporter.save(modelContext, operation: "Favorit ändern") { errorMessage = $0 }
    }

    private func isFavorite(_ food: CustomFood) -> Bool {
        favoriteFoods.contains { $0.id == food.nutritionFood.id }
    }

    private func deleteFood() {
        guard let deletingFood else { return }
        let foodID = deletingFood.nutritionFood.id
        favoriteFoods.filter { $0.id == foodID }.forEach(modelContext.delete)
        modelContext.delete(deletingFood)

        PersistenceErrorReporter.save(modelContext, operation: "Eigenes Lebensmittel löschen") { errorMessage = $0 }
        self.deletingFood = nil
    }
}

#Preview {
    NavigationStack {
        CustomFoodsView()
            .environment(\.elyraAccentColor, .orange)
    }
    .modelContainer(for: [CustomFood.self, FavoriteFood.self], inMemory: true)
}
