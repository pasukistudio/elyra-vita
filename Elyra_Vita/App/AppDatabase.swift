import SwiftData
import SwiftUI

// MARK: - AppDatabase

/// Öffnet den SwiftData-Container der App. Schlägt das fehl, bekommt die App
/// den Fehler zurück und zeigt eine Fehlerseite, statt abzustürzen.
enum AppDatabase {
    static let schema = Schema([
        UserSettings.self,
        WaterEntry.self,
        WeightEntry.self,
        NutritionEntry.self,
        CustomFood.self,
        FavoriteFood.self,
        ShoppingList.self,
        ShoppingListItem.self,
        ShoppingListItemHistory.self,
        TodoList.self,
        TodoTask.self,
        Habit.self,
        HabitCompletion.self,
        Recipe.self,
        RecipeIngredient.self,
        RecipeStep.self,
        RecipeBook.self,
        RecipeBookMembership.self,
    ])

    /// Die Daten liegen nur auf dem Gerät. `.none` muss ausdrücklich gesetzt
    /// sein, weil SwiftData sonst selbst über eine iCloud-Spiegelung entscheidet.
    static func makeContainer(
        storeURL: URL? = nil,
        inMemory: Bool = false
    ) -> Result<ModelContainer, Error> {
        let configuration: ModelConfiguration
        if let storeURL {
            configuration = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)
        } else {
            configuration = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: inMemory,
                cloudKitDatabase: .none
            )
        }
        return Result { try ModelContainer(for: schema, configurations: [configuration]) }
    }
}

// MARK: - DatabaseErrorView

/// Einfache Fehlerseite, wenn die Datenbank nicht geöffnet werden kann.
struct DatabaseErrorView: View {
    let message: String

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 48))
                .foregroundStyle(.orange)
            Text("Die Daten konnten nicht geöffnet werden")
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            Text("Starte die App neu und prüfe, ob auf dem Gerät genug Speicherplatz frei ist. "
                + "Hilft das nicht, aktualisiere die App oder starte das Gerät neu. "
                + "Deine Daten werden dabei nicht gelöscht.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview {
    DatabaseErrorView(message: "Beispielfehler")
}
