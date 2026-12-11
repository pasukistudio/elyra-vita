@testable import Elyra_Vita
import Foundation
import SwiftData
import XCTest

/// Beweist, dass ein Speicher im alten Stand (V1) mit der aktuellen App ohne
/// Datenverlust aufgeht und die neuen Felder ihre Standardwerte bekommen.
@MainActor
final class SchemaMigrationTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("schema-migration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private struct Fixture {
        let habitIDs: [UUID]
        let completionCount: Int
        let mealNames: Set<String>
        let recipeTitle: String
    }

    /// Legt einen Speicher an, wie ihn die App vor der Versionierung geschrieben
    /// hat: einfaches `Schema` aus den V1-Modellen, ohne Versionsnummer.
    private func makeLegacyStore(at url: URL, versioned: Bool) throws -> Fixture {
        let schema = versioned ? Schema(versionedSchema: AppSchemaV1.self) : Schema(AppSchemaV1.models)
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)]
        )
        let context = ModelContext(container)

        let yoga = AppSchemaV1.Habit(name: "Yoga")
        yoga.reminderHour = 7
        yoga.recurrenceRawValue = HabitRecurrence.selectedDays.rawValue
        yoga.selectedWeekdaysMask = 0b0101010
        let reading = AppSchemaV1.Habit(name: "Lesen")
        reading.timePresetRawValue = HabitTimePreset.noReminder.rawValue
        reading.sortOrder = 3
        let archived = AppSchemaV1.Habit(name: "Alt")
        archived.isArchived = true
        [yoga, reading, archived].forEach(context.insert)

        let today = Calendar.current.startOfDay(for: .now)
        for offset in 0 ..< 5 {
            let day = Calendar.current.date(byAdding: .day, value: -offset, to: today) ?? today
            context.insert(HabitCompletion(habitID: yoga.id, day: day))
        }
        context.insert(HabitCompletion(habitID: reading.id, day: today))

        context.insert(NutritionEntry(foodName: "Haferflocken", mealType: .breakfast, amount: 60, unit: "g", calories: 220))
        context.insert(NutritionEntry(foodName: "Apfel", mealType: .snack, amount: 1, unit: "Stück", calories: 80))
        let recipe = Recipe(title: "Linsensuppe", servings: 4)
        context.insert(recipe)
        context.insert(RecipeIngredient(recipeID: recipe.id, name: "Linsen", amount: "250", unit: "g"))
        context.insert(WaterEntry(amount: 250))
        try context.save()

        return Fixture(
            habitIDs: [yoga.id, reading.id, archived.id],
            completionCount: 6,
            mealNames: ["Haferflocken", "Apfel"],
            recipeTitle: "Linsensuppe"
        )
    }

    private func assertMigrated(_ container: ModelContainer, matches fixture: Fixture) throws {
        let context = ModelContext(container)
        let habits = try context.fetch(FetchDescriptor<Habit>())
        XCTAssertEqual(Set(habits.map(\.id)), Set(fixture.habitIDs))
        for habit in habits {
            XCTAssertEqual(habit.symbolName, "")
            XCTAssertEqual(habit.colorName, "")
        }
        let yoga = try XCTUnwrap(habits.first { $0.name == "Yoga" })
        XCTAssertEqual(yoga.reminderHour, 7)
        XCTAssertEqual(yoga.recurrence, .selectedDays)
        XCTAssertEqual(yoga.selectedWeekdaysMask, 0b0101010)
        // Ohne eigenes Symbol bleibt es beim Symbol nach Tageszeit und beim Grün.
        XCTAssertEqual(yoga.displaySymbol, "sunrise.fill")
        XCTAssertEqual(habits.first { $0.name == "Lesen" }?.sortOrder, 3)
        XCTAssertEqual(habits.first { $0.name == "Alt" }?.isArchived, true)

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<HabitCompletion>()), fixture.completionCount)
        let meals = try context.fetch(FetchDescriptor<NutritionEntry>())
        XCTAssertEqual(Set(meals.map(\.foodName)), fixture.mealNames)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Recipe>()).map(\.title), [fixture.recipeTitle])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<RecipeIngredient>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WaterEntry>()), 1)

        // Die neuen Felder lassen sich speichern und wieder lesen.
        yoga.symbolName = "figure.yoga"
        yoga.colorName = HabitColor.purple.rawValue
        try context.save()
        let reloaded = try ModelContext(container).fetch(FetchDescriptor<Habit>()).first { $0.name == "Yoga" }
        XCTAssertEqual(reloaded?.symbolName, "figure.yoga")
        XCTAssertEqual(reloaded?.colorName, "purple")
    }

    /// Der Weg echter Geräte: Speicher ohne Versionsnummer, geöffnet über den Plan.
    func testUnversionedV1StoreMigratesThroughPlan() throws {
        let url = directory.appendingPathComponent("legacy.store")
        let fixture = try makeLegacyStore(at: url, versioned: false)

        let schema = AppModelContainer.schema
        let container = try ModelContainer(
            for: schema,
            migrationPlan: AppMigrationPlan.self,
            configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)]
        )
        try assertMigrated(container, matches: fixture)
    }

    func testVersionedV1StoreMigratesThroughPlan() throws {
        let url = directory.appendingPathComponent("versioned.store")
        let fixture = try makeLegacyStore(at: url, versioned: true)

        let schema = AppModelContainer.schema
        let container = try ModelContainer(
            for: schema,
            migrationPlan: AppMigrationPlan.self,
            configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)]
        )
        try assertMigrated(container, matches: fixture)
    }

    /// Derselbe Pfad wie App und Mitteilungsaktionen; zweimal öffnen, damit auch
    /// ein bereits migrierter Speicher wieder aufgeht.
    func testAppContainerOpensLegacyStoreTwice() throws {
        let url = directory.appendingPathComponent("app.store")
        let fixture = try makeLegacyStore(at: url, versioned: false)

        try assertMigrated(try AppModelContainer.make(storeURL: url, inMemory: false), matches: fixture)
        let again = try AppModelContainer.make(storeURL: url, inMemory: false)
        XCTAssertEqual(try ModelContext(again).fetchCount(FetchDescriptor<Habit>()), 3)
    }

    func testMigrationPlanListsVersionsInOrder() {
        XCTAssertEqual(AppMigrationPlan.schemas.map { $0.versionIdentifier }, [
            Schema.Version(1, 0, 0),
            Schema.Version(2, 0, 0),
        ])
        XCTAssertEqual(AppMigrationPlan.stages.count, 1)
        XCTAssertTrue(AppSchemaCurrent.self == AppSchemaV2.self)
    }

    func testPickerOffersAvailableSymbolsAndSixteenColors() {
        XCTAssertEqual(HabitSymbols.all.count, 49)
        XCTAssertEqual(Set(HabitSymbols.all.map(\.name)).count, 49)
        for item in HabitSymbols.all {
            XCTAssertTrue(HabitSymbols.isAvailable(item.name), item.name)
        }
        XCTAssertEqual(HabitColor.allCases.count, 16)
        XCTAssertEqual(HabitColor.resolved(""), .green)
        XCTAssertEqual(HabitColor.resolved("unbekannt"), .green)
    }

    func testUnknownSymbolFallsBackToTimeOfDay() {
        let habit = Habit(name: "Test")
        habit.timePreset = .evening
        habit.symbolName = "gibt.es.nicht"
        XCTAssertEqual(habit.displaySymbol, "moon.stars.fill")
        habit.symbolName = "book.fill"
        XCTAssertEqual(habit.displaySymbol, "book.fill")
    }
}
