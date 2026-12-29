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
            AppSchemaV4.TodoList.self,
            AppSchemaV4.TodoTask.self,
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
            AppSchemaV4.TodoList.self,
            AppSchemaV4.TodoTask.self,
            AppSchemaV2.Habit.self,
            HabitCompletion.self,
            Recipe.self,
            RecipeIngredient.self,
            RecipeStep.self,
            RecipeBook.self,
            RecipeBookMembership.self,
        ]
    }
}

extension AppSchemaV2 {
    /// Eingefrorener Stand von `Habit` mit Symbol und Farbe, vor der neuen
    /// Planung. Nicht mehr ändern (siehe `AppSchemaV1.Habit`).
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
        var symbolName: String = ""
        var colorName: String = ""

        init(name: String) {
            self.name = name
        }
    }
}

/// Optik 2.0 (9): `Habit` bekommt `weekdayTimesRaw` (eigene Uhrzeit je Wochentag,
/// leer = alle Tage zur gemeinsamen Uhrzeit) und `monthDay` (fester Tag im Monat,
/// 0 = letzter Tag; nur für die neue Wiederholung „monthDay“ von Bedeutung).
enum AppSchemaV3: VersionedSchema {
    nonisolated static let versionIdentifier = Schema.Version(3, 0, 0)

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
            AppSchemaV4.TodoList.self,
            AppSchemaV4.TodoTask.self,
            AppSchemaV3.Habit.self,
            HabitCompletion.self,
            Recipe.self,
            RecipeIngredient.self,
            RecipeStep.self,
            RecipeBook.self,
            RecipeBookMembership.self,
        ]
    }
}

extension AppSchemaV3 {
    /// Eingefrorener Stand von `Habit` mit Uhrzeit je Tag und Monatstag, vor der
    /// Health-Automatik. Nicht mehr ändern (siehe `AppSchemaV1.Habit`).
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
        var symbolName: String = ""
        var colorName: String = ""
        var weekdayTimesRaw: String = ""
        var monthDay: Int = 0

        init(name: String) {
            self.name = name
        }
    }
}

/// Optik 2.0 (10): `Habit` bekommt die Health-Automatik: `autoMetricRaw`
/// (leer = aus), `autoTarget`, `autoCheckedDay` (Tag, an dem Apple Health
/// abgehakt hat) und `autoPausedDay` (Tag, an dem der Nutzer den Haken
/// zurückgenommen hat). Ohne Kennzahl verhält sich jede Gewohnheit wie vorher.
enum AppSchemaV4: VersionedSchema {
    nonisolated static let versionIdentifier = Schema.Version(4, 0, 0)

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
            AppSchemaV4.TodoList.self,
            AppSchemaV4.TodoTask.self,
            AppSchemaV5.Habit.self,
            HabitCompletion.self,
            Recipe.self,
            RecipeIngredient.self,
            RecipeStep.self,
            RecipeBook.self,
            RecipeBookMembership.self,
        ]
    }
}


extension AppSchemaV4 {
    /// Eingefrorener Stand von `TodoList` vor den Haushaltspunkten. Nicht mehr
    /// ändern (siehe `AppSchemaV1.Habit`). Gilt unverändert für V1 bis V4.
    @Model
    final class TodoList {
        var id: UUID = UUID()
        var name: String = ""
        var ownerIdentifier: String = ""
        var shareIdentifier: String = ""
        var isArchived: Bool = false
        var createdAt: Date = Date()
        var updatedAt: Date = Date()

        init(name: String) {
            self.name = name
        }
    }

    /// Eingefrorener Stand von `TodoTask` vor den Haushaltspunkten. Nicht mehr
    /// ändern (siehe `AppSchemaV1.Habit`). Gilt unverändert für V1 bis V4.
    @Model
    final class TodoTask {
        var id: UUID = UUID()
        var listID: UUID = UUID()
        var title: String = ""
        var note: String = ""
        var dueDate: Date?
        var priority: Int = 1
        var sortOrder: Int = 0
        var isCompleted: Bool = false
        var completedAt: Date?
        var createdAt: Date = Date()
        var updatedAt: Date = Date()

        init(listID: UUID, title: String) {
            self.listID = listID
            self.title = title
        }
    }
}

/// Haushaltspunkte (#185): `TodoList` bekommt `countsPoints`, `TodoTask` die
/// Wiederholung (`recurrenceRawValue`, `intervalDays`, `weekday`), `points`,
/// `nextDue` (reines Datum) und `reminderMinutes`. Neu ist `TaskCompletion`
/// (Erledigungen, nur vom Server). Ohne Wiederholung bleibt jede Aufgabe, wie sie war.
enum AppSchemaV5: VersionedSchema {
    nonisolated static let versionIdentifier = Schema.Version(5, 0, 0)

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
            AppSchemaV6.TodoTask.self,
            TaskCompletion.self,
            AppSchemaV5.Habit.self,
            HabitCompletion.self,
            Recipe.self,
            RecipeIngredient.self,
            RecipeStep.self,
            RecipeBook.self,
            RecipeBookMembership.self,
        ]
    }
}

extension AppSchemaV5 {
    /// Eingefrorener Stand von `Habit` mit Health-Automatik, vor den Pausen.
    /// Nicht mehr ändern (siehe `AppSchemaV1.Habit`). Gilt unverändert für V4 und V5.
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
        var symbolName: String = ""
        var colorName: String = ""
        var weekdayTimesRaw: String = ""
        var monthDay: Int = 0
        var autoMetricRaw: String = ""
        var autoTarget: Double = 0
        var autoCheckedDay: Date?
        var autoPausedDay: Date?

        init(name: String) {
            self.name = name
        }
    }
}

/// Gewohnheiten pausieren: `Habit` bekommt `pausesRaw` (Pausenzeiträume als
/// Text, leer = nie pausiert). Ohne Pause verhält sich jede Gewohnheit wie vorher.
enum AppSchemaV6: VersionedSchema {
    nonisolated static let versionIdentifier = Schema.Version(6, 0, 0)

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
            AppSchemaV6.TodoTask.self,
            TaskCompletion.self,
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

extension AppSchemaV6 {
    /// Eingefrorener Stand von `TodoTask` mit Haushaltspunkten, vor den mehreren
    /// Wochentagen. Nicht mehr ändern (siehe `AppSchemaV1.Habit`). Gilt
    /// unverändert für V5 und V6.
    @Model
    final class TodoTask {
        var id: UUID = UUID()
        var listID: UUID = UUID()
        var title: String = ""
        var note: String = ""
        var dueDate: Date?
        var priority: Int = 1
        var sortOrder: Int = 0
        var isCompleted: Bool = false
        var completedAt: Date?
        var createdAt: Date = Date()
        var updatedAt: Date = Date()
        var recurrenceRawValue: String = "none"
        var intervalDays: Int = 1
        var weekday: Int?
        var points: Int = 1
        var nextDue: String?
        var reminderMinutes: Int?

        init(listID: UUID, title: String) {
            self.listID = listID
            self.title = title
        }
    }
}

/// Mehrere Wochentage: `TodoTask` bekommt `weekdaysMask` (0 = nur `weekday`,
/// wie bisher). Jede Aufgabe behält ihren einen Wochentag.
enum AppSchemaV7: VersionedSchema {
    nonisolated static let versionIdentifier = Schema.Version(7, 0, 0)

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
            AppSchemaV7.TodoTask.self,
            TaskCompletion.self,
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

extension AppSchemaV7 {
    /// Eingefrorener Stand von `TodoTask` mit mehreren Wochentagen, vor der
    /// Anzahl je Woche oder Monat. Nicht mehr ändern (siehe `AppSchemaV1.Habit`).
    @Model
    final class TodoTask {
        var id: UUID = UUID()
        var listID: UUID = UUID()
        var title: String = ""
        var note: String = ""
        var dueDate: Date?
        var priority: Int = 1
        var sortOrder: Int = 0
        var isCompleted: Bool = false
        var completedAt: Date?
        var createdAt: Date = Date()
        var updatedAt: Date = Date()
        var recurrenceRawValue: String = "none"
        var intervalDays: Int = 1
        var weekday: Int?
        var weekdaysMask: Int = 0
        var points: Int = 1
        var nextDue: String?
        var reminderMinutes: Int?

        init(listID: UUID, title: String) {
            self.listID = listID
            self.title = title
        }
    }
}

/// x-mal pro Woche oder Monat: `TodoTask` bekommt `timesPerPeriod` (0 = keine
/// Anzahl, wie bisher). Jede Aufgabe behält ihren Plan.
enum AppSchemaV8: VersionedSchema {
    nonisolated static let versionIdentifier = Schema.Version(8, 0, 0)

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
            AppSchemaV8.TodoTask.self,
            TaskCompletion.self,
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

extension AppSchemaV8 {
    /// Eingefrorener Stand von `TodoTask` mit der Anzahl je Woche oder Monat,
    /// vor Symbol und Farbe. Nicht mehr ändern (siehe `AppSchemaV1.Habit`).
    @Model
    final class TodoTask {
        var id: UUID = UUID()
        var listID: UUID = UUID()
        var title: String = ""
        var note: String = ""
        var dueDate: Date?
        var priority: Int = 1
        var sortOrder: Int = 0
        var isCompleted: Bool = false
        var completedAt: Date?
        var createdAt: Date = Date()
        var updatedAt: Date = Date()
        var recurrenceRawValue: String = "none"
        var intervalDays: Int = 1
        var weekday: Int?
        var weekdaysMask: Int = 0
        var timesPerPeriod: Int = 0
        var points: Int = 1
        var nextDue: String?
        var reminderMinutes: Int?

        init(listID: UUID, title: String) {
            self.listID = listID
            self.title = title
        }
    }
}

/// Symbol und Farbe je Aufgabe: `TodoTask` bekommt `symbolName` und `colorName`
/// (leer = automatisch, wie bisher).
enum AppSchemaV9: VersionedSchema {
    nonisolated static let versionIdentifier = Schema.Version(9, 0, 0)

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
            TaskCompletion.self,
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
typealias AppSchemaCurrent = AppSchemaV9

/// Alle Versionen in Reihenfolge und die Schritte dazwischen.
enum AppMigrationPlan: SchemaMigrationPlan {
    nonisolated static var schemas: [any VersionedSchema.Type] {
        [AppSchemaV1.self, AppSchemaV2.self, AppSchemaV3.self, AppSchemaV4.self, AppSchemaV5.self, AppSchemaV6.self,
         AppSchemaV7.self, AppSchemaV8.self, AppSchemaV9.self]
    }

    nonisolated static var stages: [MigrationStage] {
        [migrateV1toV2, migrateV2toV3, migrateV3toV4, migrateV4toV5, migrateV5toV6, migrateV6toV7, migrateV7toV8,
         migrateV8toV9]
    }

    /// Neue Felder mit Standardwert: Bestehende Gewohnheiten behalten Symbol
    /// nach Tageszeit und das Grün der Gewohnheiten.
    nonisolated static let migrateV1toV2 = MigrationStage.lightweight(
        fromVersion: AppSchemaV1.self,
        toVersion: AppSchemaV2.self
    )

    /// Neue Felder mit Standardwert: leere Uhrzeiten je Tag heißen „alle Tage zur
    /// bisherigen Uhrzeit“; `monthDay` wird nur von der neuen Wiederholung gelesen.
    /// Bestehende Gewohnheiten verhalten sich dadurch genau wie vorher.
    nonisolated static let migrateV2toV3 = MigrationStage.lightweight(
        fromVersion: AppSchemaV2.self,
        toVersion: AppSchemaV3.self
    )

    /// Neue Felder mit Standardwert: leere Kennzahl heißt „keine Automatik“,
    /// die beiden Tage sind leer. Bestehende Gewohnheiten bleiben unverändert.
    nonisolated static let migrateV3toV4 = MigrationStage.lightweight(
        fromVersion: AppSchemaV3.self,
        toVersion: AppSchemaV4.self
    )

    /// Neue Felder mit Standardwert und eine neue, leere Tabelle: Alle Aufgaben
    /// bleiben einmalig ohne Punkte, alle Listen zählen keine Punkte.
    nonisolated static let migrateV4toV5 = MigrationStage.lightweight(
        fromVersion: AppSchemaV4.self,
        toVersion: AppSchemaV5.self
    )

    /// Neues Feld mit Standardwert: Leere Pausen heißen „nie pausiert“.
    /// Serien, Fälligkeit und Erinnerungen bleiben unverändert.
    nonisolated static let migrateV5toV6 = MigrationStage.lightweight(
        fromVersion: AppSchemaV5.self,
        toVersion: AppSchemaV6.self
    )

    /// Neues Feld mit Standardwert: 0 heißt „nur der eine Wochentag“. Plan,
    /// Fälligkeit und Abgleich bleiben unverändert.
    nonisolated static let migrateV6toV7 = MigrationStage.lightweight(
        fromVersion: AppSchemaV6.self,
        toVersion: AppSchemaV7.self
    )

    /// Neues Feld mit Standardwert: 0 heißt „keine Anzahl je Zeitraum“. Plan,
    /// Fälligkeit und Abgleich bleiben unverändert.
    nonisolated static let migrateV7toV8 = MigrationStage.lightweight(
        fromVersion: AppSchemaV7.self,
        toVersion: AppSchemaV8.self
    )

    /// Neue Felder mit Standardwert: leer heißt „automatisch“. Alle Aufgaben
    /// behalten ihr Symbol nach dem Namen und die Farbe des Bereichs.
    nonisolated static let migrateV8toV9 = MigrationStage.lightweight(
        fromVersion: AppSchemaV8.self,
        toVersion: AppSchemaV9.self
    )
}
