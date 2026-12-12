import SwiftData
import SwiftUI

// MARK: - FavoritesView

/// Eigene Übersicht für favorisierte Lebensmittel.
struct FavoritesView: View {
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \FavoriteFood.updatedAt, order: .reverse)
    private var favoriteFoods: [FavoriteFood]

    let selectedDate: Date
    @Environment(\.elyraAccentColor) private var accentColor

    @State private var selectedFood: NutritionFood?
    @State private var errorMessage: String?

    var body: some View {
        List {
            if favoriteFoods.isEmpty {
                ContentUnavailableView(
                    "Noch keine Favoriten",
                    systemImage: "star",
                    description: Text("Wische im Tagebuch einen Eintrag nach rechts oder halte ihn gedrückt, um ihn als Favorit zu markieren.")
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(favoriteFoods) { favorite in
                    Button {
                        selectedFood = favorite.nutritionFood
                    } label: {
                        favoriteRow(favorite)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Aus Favoriten entfernen", systemImage: "star.slash") {
                            removeFavorite(favorite)
                        }
                    }
                }
            }
        }
        .vitaList()
        .navigationTitle("Meine Favoriten")
        .sheet(item: $selectedFood) { food in
            FavoriteQuickAddView(
                selectedDate: selectedDate,
                food: food
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationBackground(Color(.systemBackground))
        }
        .alert("Favorit konnte nicht entfernt werden", isPresented: Binding(
            get: { errorMessage != nil },
            set: {
                if !$0 {
                    errorMessage = nil
                }
            }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "Unbekannter Speicherfehler.")
        }
    }

    /// „52 kcal / 100 g“, bei Portionen „520 kcal / Portion“; mit Marke davor.
    static func subtitle(for favorite: FavoriteFood) -> String {
        let kcal: String
        if favorite.unit == "portion" {
            kcal = "\(VitaFormat.kcal(favorite.caloriesPer100 / 100)) / Portion"
        } else {
            kcal = "\(VitaFormat.kcal(favorite.caloriesPer100)) / 100 \(favorite.unit)"
        }
        return favorite.brand.isEmpty ? kcal : "\(favorite.brand) · \(kcal)"
    }

    private func favoriteRow(_ favorite: FavoriteFood) -> some View {
        HStack(spacing: 12) {
            VitaSymbolBadge(systemImage: "star.fill", color: VitaPalette.favorite)

            VStack(alignment: .leading, spacing: 3) {
                Text(favorite.name)
                    .font(.body.weight(.semibold))
                Text(
                    Self.subtitle(for: favorite)
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func removeFavorite(_ favorite: FavoriteFood) {
        modelContext.delete(favorite)

        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            errorMessage = error.localizedDescription
        }
    }
}

#Preview {
    NavigationStack {
        FavoritesView(selectedDate: .now)
            .environment(\.elyraAccentColor, .orange)
    }
    .modelContainer(for: [FavoriteFood.self, NutritionEntry.self, CustomFood.self], inMemory: true)
}
