import Foundation
import SwiftData

// MARK: - Versioniertes Schema

// So ändert sich das Datenmodell, ohne dass Daten auf dem Gerät verloren gehen:
//
// - Jede Version ist ein `VersionedSchema` mit allen Modellen.
// - Ändert sich ein Modell, bekommt die ALTE Version eine eingefrorene Kopie der
//   Klasse in ihrem Namensraum (z. B. `AppSchemaV1.Habit`). Nur die gespeicherten
//   Eigenschaften zählen; Methoden braucht die Kopie nicht. Der Name der Klasse
//   bleibt gleich, damit SwiftData dieselbe Tabelle wiedererkennt.
// - Unveränderte Modelle teilen sich die aktuelle Klasse in allen Versionen.
// - Die neueste Version nutzt immer die aktuellen Klassen der App.
// - `AppMigrationPlan` führt die Schritte zwischen den Versionen auf. Neue Felder
//   mit Standardwert reichen als leichter Schritt (`.lightweight`).
//
// Speicher von vor der Versionierung haben keine Versionsnummer. SwiftData
// erkennt sie an den Prüfsummen der Tabellen; deshalb muss V1 exakt dem alten
// Stand entsprechen.

/// Stand bis Optik 2.0 (7): das erste ausgelieferte Datenmodell.
enum AppSchemaV1: VersionedSchema {
    nonisolated static let versionIdentifier = Schema.Version(1, 0, 0)

    nonisolated static var models: [any PersistentModel.Type] {
        [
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
            AppSchemaV1.Habit.self,
            HabitCompletion.self,
            Recipe.self,
            RecipeIngredient.self,
            RecipeStep.self,
            RecipeBook.self,
            RecipeBookMembership.self,
        ]
    }
}

extension AppSchemaV1 {
    /// Eingefrorener Stand von `Habit` vor Symbol und Farbe. Nicht mehr ändern:
    /// Name, Typ und Optionalität jeder Eigenschaft bilden die Prüfsumme, an der
    /// SwiftData alte Speicher erkennt.
    @Model
    final class Habit {
        var id: UUID = UUID()
        var name: String = ""
        var note: String = ""
        var recurrenceRawValue: String = "daily"
        var selectedWeekdaysMask: Int = 0
        var targetCount: Int = 1
        var anchorDate: Date = Date()
        var timePresetRawValue: String = "morning"
        var reminderHour: Int = 8
        var reminderMinute: Int = 0
        var isArchived: Bool = false
        var sortOrder: Int = 0
        var createdAt: Date = Date()
        var updatedAt: Date = Date()

        init(name: String) {
            self.name = name
        }
    }
}

/// Optik 2.0 (8): `Habit` bekommt `symbolName` und `colorName` (leer = wie bisher).
enum AppSchemaV2: VersionedSchema {
    nonisolated static let versionIdentifier = Schema.Version(2, 0, 0)

    nonisolated static var models: [any PersistentModel.Type] {
        [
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
        ]
    }
}

/// Aktuelle Version der App.
typealias AppSchemaCurrent = AppSchemaV2

/// Alle Versionen in Reihenfolge und die Schritte dazwischen.
enum AppMigrationPlan: SchemaMigrationPlan {
    nonisolated static var schemas: [any VersionedSchema.Type] {
        [AppSchemaV1.self, AppSchemaV2.self]
    }

    nonisolated static var stages: [MigrationStage] {
        [migrateV1toV2]
    }

    /// Neue Felder mit Standardwert: Bestehende Gewohnheiten behalten Symbol
    /// nach Tageszeit und das Grün der Gewohnheiten.
    nonisolated static let migrateV1toV2 = MigrationStage.lightweight(
        fromVersion: AppSchemaV1.self,
        toVersion: AppSchemaV2.self
    )
}
