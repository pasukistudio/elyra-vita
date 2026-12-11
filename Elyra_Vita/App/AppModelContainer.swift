import Foundation
import SwiftData

/// Baut den SwiftData-Container der App. Die App und die Mitteilungsaktionen
/// im Hintergrund öffnen damit denselben Speicher.
enum AppModelContainer {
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

    /// Die Daten bleiben nach dem Neustart erhalten und liegen nur auf dem Gerät.
    /// `.none` muss ausdrücklich gesetzt sein, weil SwiftData sonst selbst über
    /// eine iCloud-Spiegelung entscheidet.
    static func make() throws -> ModelContainer {
        try make(storeURL: nil, inMemory: false)
    }

    static func make(storeURL: URL?, inMemory: Bool) throws -> ModelContainer {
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
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    /// Wie `make`, liefert aber den Fehler zurück. Die App zeigt dann eine
    /// Fehlerseite, statt abzustürzen.
    static func result(storeURL: URL? = nil, inMemory: Bool = false) -> Result<ModelContainer, Error> {
        Result { try make(storeURL: storeURL, inMemory: inMemory) }
    }

    /// Der eine Container des Prozesses. Die App-Szene und die Mitteilungsaktionen
    /// verwenden ihn gemeinsam, damit ein Abschluss aus der Mitteilung sofort in
    /// der laufenden Oberfläche ankommt und keine zweite Kopie des Speichers entsteht.
    static let sharedResult: Result<ModelContainer, Error> = result()

    static func shared() throws -> ModelContainer {
        try sharedResult.get()
    }
}
