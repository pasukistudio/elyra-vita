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
        let configuration = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: false,
            cloudKitDatabase: .none
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}
