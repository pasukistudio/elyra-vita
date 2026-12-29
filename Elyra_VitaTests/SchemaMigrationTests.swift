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
            // Felder aus V3: leer bzw. 0, also Verhalten wie bisher.
            XCTAssertEqual(habit.weekdayTimesRaw, "")
            XCTAssertEqual(habit.monthDay, 0)
            XCTAssertFalse(habit.hasPerDayTimes)
            // Felder aus V4: Health-Automatik aus.
            XCTAssertEqual(habit.autoMetricRaw, "")
            XCTAssertEqual(habit.autoTarget, 0)
            XCTAssertNil(habit.autoCheckedDay)
            XCTAssertNil(habit.autoPausedDay)
            XCTAssertFalse(habit.hasHealthAutomation)
            // Feld aus V6: nie pausiert.
            XCTAssertEqual(habit.pausesRaw, "")
            XCTAssertFalse(habit.isPaused(on: .now))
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
            Schema.Version(3, 0, 0),
            Schema.Version(4, 0, 0),
            Schema.Version(5, 0, 0),
            Schema.Version(6, 0, 0),
            Schema.Version(7, 0, 0),
            Schema.Version(8, 0, 0),
            Schema.Version(9, 0, 0),
        ])
        XCTAssertEqual(AppMigrationPlan.stages.count, 8)
        XCTAssertTrue(AppSchemaCurrent.self == AppSchemaV9.self)
    }

    // MARK: - V2 nach V3

    /// Speicher, wie ihn Optik 2.0 (8) schreibt: versioniert, V2, mit Symbol und Farbe.
    private func makeV2Store(at url: URL) throws -> (habitIDs: Set<UUID>, completions: Int) {
        let schema = Schema(versionedSchema: AppSchemaV2.self)
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)]
        )
        let context = ModelContext(container)

        let work = AppSchemaV2.Habit(name: "Stunden schreiben")
        work.recurrenceRawValue = HabitRecurrence.selectedDays.rawValue
        work.selectedWeekdaysMask = 0b0111110
        work.timePresetRawValue = HabitTimePreset.custom.rawValue
        work.reminderHour = 15
        work.symbolName = "pencil"
        work.colorName = "blue"
        let run = AppSchemaV2.Habit(name: "Laufen")
        run.recurrenceRawValue = HabitRecurrence.weekly.rawValue
        run.targetCount = 3
        let clean = AppSchemaV2.Habit(name: "Großputz")
        clean.recurrenceRawValue = HabitRecurrence.monthly.rawValue
        clean.targetCount = 2
        clean.sortOrder = 4
        [work, run, clean].forEach(context.insert)
        let today = Calendar.current.startOfDay(for: .now)
        for offset in 0 ..< 4 {
            context.insert(HabitCompletion(
                habitID: work.id,
                day: Calendar.current.date(byAdding: .day, value: -offset, to: today) ?? today
            ))
        }
        context.insert(HabitCompletion(habitID: run.id, day: today))
        context.insert(TodoList(name: "Haushalt"))
        try context.save()
        return ([work.id, run.id, clean.id], 5)
    }

    func testV2StoreMigratesToV3WithoutChanges() throws {
        let url = directory.appendingPathComponent("v2.store")
        let fixture = try makeV2Store(at: url)

        let container = try AppModelContainer.make(storeURL: url, inMemory: false)
        let context = ModelContext(container)
        let habits = try context.fetch(FetchDescriptor<Habit>())
        XCTAssertEqual(Set(habits.map(\.id)), fixture.habitIDs)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<HabitCompletion>()), fixture.completions)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TodoList>()), 1)

        let work = try XCTUnwrap(habits.first { $0.name == "Stunden schreiben" })
        XCTAssertEqual(work.recurrence, .selectedDays)
        XCTAssertEqual(work.selectedWeekdaysMask, 0b0111110)
        XCTAssertEqual(work.symbolName, "pencil")
        XCTAssertEqual(work.colorName, "blue")
        XCTAssertEqual(work.weekdayTimesRaw, "")
        for weekday in 1 ... 7 {
            XCTAssertEqual(work.time(for: weekday), DateComponents(hour: 15, minute: 0))
        }
        let run = try XCTUnwrap(habits.first { $0.name == "Laufen" })
        XCTAssertEqual(run.recurrence, .weekly)
        XCTAssertEqual(run.targetCount, 3)
        let clean = try XCTUnwrap(habits.first { $0.name == "Großputz" })
        XCTAssertEqual(clean.recurrence, .monthly)
        XCTAssertEqual(clean.targetCount, 2)
        XCTAssertEqual(clean.sortOrder, 4)
        XCTAssertEqual(clean.monthDay, 0)

        // Neue Felder speichern und nach erneutem Öffnen wieder lesen.
        work.weekdayTimesRaw = "6=13:00"
        clean.recurrence = .monthDay
        clean.monthDay = 31
        try context.save()
        let again = ModelContext(try AppModelContainer.make(storeURL: url, inMemory: false))
        let reloaded = try again.fetch(FetchDescriptor<Habit>())
        XCTAssertEqual(reloaded.count, 3)
        XCTAssertEqual(reloaded.first { $0.name == "Stunden schreiben" }?.time(for: 6), DateComponents(hour: 13, minute: 0))
        XCTAssertEqual(reloaded.first { $0.name == "Großputz" }?.monthDay, 31)
        XCTAssertEqual(reloaded.first { $0.name == "Großputz" }?.recurrence, .monthDay)
        XCTAssertEqual(try again.fetchCount(FetchDescriptor<HabitCompletion>()), fixture.completions)
    }

    // MARK: - V3 nach V4

    /// Speicher, wie ihn Optik 2.0 (9) schreibt: versioniert, V3, mit Uhrzeit je Tag.
    private func makeV3Store(at url: URL) throws -> (habitIDs: Set<UUID>, completions: Int) {
        let schema = Schema(versionedSchema: AppSchemaV3.self)
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)]
        )
        let context = ModelContext(container)

        let work = AppSchemaV3.Habit(name: "Stunden schreiben")
        work.recurrenceRawValue = HabitRecurrence.selectedDays.rawValue
        work.selectedWeekdaysMask = 0b0111110
        work.timePresetRawValue = HabitTimePreset.custom.rawValue
        work.reminderHour = 15
        work.weekdayTimesRaw = "6=13:00"
        work.symbolName = "pencil"
        work.colorName = "blue"
        let walk = AppSchemaV3.Habit(name: "Spazieren")
        walk.sortOrder = 2
        let rent = AppSchemaV3.Habit(name: "Miete")
        rent.recurrenceRawValue = HabitRecurrence.monthDay.rawValue
        rent.monthDay = 0
        let old = AppSchemaV3.Habit(name: "Alt")
        old.isArchived = true
        [work, walk, rent, old].forEach(context.insert)
        let today = Calendar.current.startOfDay(for: .now)
        for offset in 0 ..< 6 {
            context.insert(HabitCompletion(
                habitID: walk.id,
                day: Calendar.current.date(byAdding: .day, value: -offset, to: today) ?? today
            ))
        }
        context.insert(HabitCompletion(habitID: work.id, day: today))
        context.insert(TodoList(name: "Haushalt"))
        context.insert(WaterEntry(amount: 300))
        try context.save()
        return ([work.id, walk.id, rent.id, old.id], 7)
    }

    func testV3StoreMigratesToV4WithAutomationOff() throws {
        let url = directory.appendingPathComponent("v3.store")
        let fixture = try makeV3Store(at: url)

        // Ausdrücklich über den Plan, ohne die Ausweichöffnung der App.
        let schema = AppModelContainer.schema
        let planned = try ModelContainer(
            for: schema,
            migrationPlan: AppMigrationPlan.self,
            configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)]
        )
        XCTAssertEqual(try ModelContext(planned).fetchCount(FetchDescriptor<Habit>()), 4)

        let container = try AppModelContainer.make(storeURL: url, inMemory: false)
        let context = ModelContext(container)
        let habits = try context.fetch(FetchDescriptor<Habit>())
        XCTAssertEqual(Set(habits.map(\.id)), fixture.habitIDs)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<HabitCompletion>()), fixture.completions)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TodoList>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WaterEntry>()), 1)
        for habit in habits {
            XCTAssertEqual(habit.autoMetricRaw, "")
            XCTAssertEqual(habit.autoTarget, 0)
            XCTAssertNil(habit.autoCheckedDay)
            XCTAssertNil(habit.autoPausedDay)
            XCTAssertNil(habit.autoMetric)
        }

        let work = try XCTUnwrap(habits.first { $0.name == "Stunden schreiben" })
        XCTAssertEqual(work.recurrence, .selectedDays)
        XCTAssertEqual(work.selectedWeekdaysMask, 0b0111110)
        XCTAssertEqual(work.time(for: 6), DateComponents(hour: 13, minute: 0))
        XCTAssertEqual(work.time(for: 2), DateComponents(hour: 15, minute: 0))
        XCTAssertEqual(work.symbolName, "pencil")
        XCTAssertEqual(work.colorName, "blue")
        XCTAssertEqual(habits.first { $0.name == "Spazieren" }?.sortOrder, 2)
        XCTAssertEqual(habits.first { $0.name == "Miete" }?.recurrence, .monthDay)
        XCTAssertEqual(habits.first { $0.name == "Alt" }?.isArchived, true)

        // Ohne Kennzahl hakt die Auswertung nichts ab, auch bei hohen Werten.
        let checked = try HabitAutoCheck.apply(
            values: [.steps: 50000, .activeEnergy: 5000, .workoutMinutes: 600, .sleepHours: 14],
            in: context
        )
        XCTAssertTrue(checked.isEmpty)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<HabitCompletion>()), fixture.completions)

        // Neue Felder speichern und nach erneutem Öffnen wieder lesen.
        let walk = try XCTUnwrap(habits.first { $0.name == "Spazieren" })
        walk.autoMetricRaw = HabitAutoMetric.steps.rawValue
        walk.autoTarget = 8000
        walk.autoPausedDay = Calendar.current.startOfDay(for: .now)
        try context.save()
        let again = ModelContext(try AppModelContainer.make(storeURL: url, inMemory: false))
        let reloaded = try XCTUnwrap(try again.fetch(FetchDescriptor<Habit>()).first { $0.name == "Spazieren" })
        XCTAssertEqual(reloaded.autoMetric, .steps)
        XCTAssertEqual(reloaded.autoTarget, 8000)
        XCTAssertTrue(reloaded.isAutoPaused(on: .now))
        XCTAssertEqual(try again.fetchCount(FetchDescriptor<Habit>()), 4)
        XCTAssertEqual(try again.fetchCount(FetchDescriptor<HabitCompletion>()), fixture.completions)
    }

    // MARK: - V5 nach V6

    /// Speicher im Stand V5 (Haushaltspunkte): Gewohnheiten mit Automatik und
    /// Abschlüssen gehen ohne Verlust auf, keine ist pausiert.
    func testV5StoreMigratesToV6WithoutPauses() throws {
        let url = directory.appendingPathComponent("v5.store")
        let schema = Schema(versionedSchema: AppSchemaV5.self)
        var ids: Set<UUID> = []
        do {
            let container = try ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)]
            )
            let context = ModelContext(container)
            let work = AppSchemaV5.Habit(name: "Stunden schreiben")
            work.recurrenceRawValue = HabitRecurrence.selectedDays.rawValue
            work.selectedWeekdaysMask = 0b0111110
            work.weekdayTimesRaw = "6=13:00"
            work.colorName = "blue"
            let walk = AppSchemaV5.Habit(name: "Spazieren")
            walk.autoMetricRaw = HabitAutoMetric.steps.rawValue
            walk.autoTarget = 8000
            let run = AppSchemaV5.Habit(name: "Laufen")
            run.recurrenceRawValue = HabitRecurrence.weekly.rawValue
            run.targetCount = 3
            [work, walk, run].forEach(context.insert)
            ids = [work.id, walk.id, run.id]
            let today = Calendar.current.startOfDay(for: .now)
            for offset in 0 ..< 5 {
                context.insert(HabitCompletion(
                    habitID: walk.id,
                    day: Calendar.current.date(byAdding: .day, value: -offset, to: today) ?? today
                ))
            }
            context.insert(TodoList(name: "Haushalt"))
            try context.save()
        }

        let planned = try ModelContainer(
            for: AppModelContainer.schema,
            migrationPlan: AppMigrationPlan.self,
            configurations: [ModelConfiguration(schema: AppModelContainer.schema, url: url, cloudKitDatabase: .none)]
        )
        let context = ModelContext(planned)
        let habits = try context.fetch(FetchDescriptor<Habit>())
        XCTAssertEqual(Set(habits.map(\.id)), ids)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<HabitCompletion>()), 5)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TodoList>()), 1)
        for habit in habits {
            XCTAssertEqual(habit.pausesRaw, "")
            XCTAssertNil(habit.currentOrUpcomingPause())
        }
        let work = try XCTUnwrap(habits.first { $0.name == "Stunden schreiben" })
        XCTAssertEqual(work.time(for: 6), DateComponents(hour: 13, minute: 0))
        XCTAssertEqual(work.colorName, "blue")
        let walk = try XCTUnwrap(habits.first { $0.name == "Spazieren" })
        XCTAssertEqual(walk.autoMetric, .steps)
        XCTAssertEqual(walk.currentStreak(completionDays: try context.fetch(FetchDescriptor<HabitCompletion>()).map(\.day)), 5)
        XCTAssertEqual(habits.first { $0.name == "Laufen" }?.targetCount, 3)

        // Pause speichern und nach erneutem Öffnen wieder lesen.
        walk.addPause(HabitPause(start: Calendar.current.startOfDay(for: .now), end: nil))
        try context.save()
        let again = ModelContext(try AppModelContainer.make(storeURL: url, inMemory: false))
        let reloaded = try XCTUnwrap(try again.fetch(FetchDescriptor<Habit>()).first { $0.name == "Spazieren" })
        XCTAssertTrue(reloaded.isPaused(on: .now))
        XCTAssertFalse(reloaded.isDue(on: .now))
        XCTAssertEqual(try again.fetchCount(FetchDescriptor<HabitCompletion>()), 5)
    }

    // MARK: - V8 nach V9

    /// Speicher im Stand V8: Aufgaben behalten Plan, Punkte und Haken; Symbol
    /// und Farbe sind automatisch und lassen sich danach wählen.
    func testV8StoreMigratesToV9WithAutomaticAppearance() throws {
        let url = directory.appendingPathComponent("v8.store")
        let schema = Schema(versionedSchema: AppSchemaV8.self)
        let listID = UUID()
        do {
            let container = try ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)]
            )
            let context = ModelContext(container)
            let vacuum = AppSchemaV8.TodoTask(listID: listID, title: "Staubsaugen")
            vacuum.recurrenceRawValue = "per_week"
            vacuum.timesPerPeriod = 2
            vacuum.points = 4
            vacuum.nextDue = "2026-12-14"
            vacuum.reminderMinutes = 540
            let done = AppSchemaV8.TodoTask(listID: listID, title: "Paket abholen")
            done.note = "Filiale"
            done.isCompleted = true
            done.sortOrder = 3
            let trash = AppSchemaV8.TodoTask(listID: listID, title: "Müll")
            trash.recurrenceRawValue = "weekly"
            trash.weekday = 1
            trash.weekdaysMask = 9
            [vacuum, done, trash].forEach(context.insert)
            try context.save()
        }

        let context = ModelContext(try AppModelContainer.make(storeURL: url, inMemory: false))
        let tasks = try context.fetch(FetchDescriptor<TodoTask>())
        XCTAssertEqual(Set(tasks.map(\.title)), ["Staubsaugen", "Paket abholen", "Müll"])
        for task in tasks {
            XCTAssertEqual(task.listID, listID)
            XCTAssertEqual(task.symbolName, "")
            XCTAssertEqual(task.colorName, "")
            XCTAssertEqual(task.displaySymbol, TaskSymbol.name(for: task.title))
            XCTAssertNil(task.displayColor)
        }
        let vacuum = try XCTUnwrap(tasks.first { $0.title == "Staubsaugen" })
        XCTAssertEqual(vacuum.recurrence, .perWeek)
        XCTAssertEqual(vacuum.timesPerPeriod, 2)
        XCTAssertEqual(vacuum.points, 4)
        XCTAssertEqual(vacuum.nextDue, "2026-12-14")
        XCTAssertEqual(vacuum.reminderMinutes, 540)
        let done = try XCTUnwrap(tasks.first { $0.title == "Paket abholen" })
        XCTAssertTrue(done.isCompleted)
        XCTAssertEqual(done.note, "Filiale")
        XCTAssertEqual(done.sortOrder, 3)
        XCTAssertEqual(tasks.first { $0.title == "Müll" }?.weekdaysMask, 9)

        vacuum.update(symbolName: "house.fill", colorName: "teal")
        try context.save()
        let again = ModelContext(try AppModelContainer.make(storeURL: url, inMemory: false))
        let reloaded = try XCTUnwrap(try again.fetch(FetchDescriptor<TodoTask>()).first { $0.title == "Staubsaugen" })
        XCTAssertEqual(reloaded.displaySymbol, "house.fill")
        XCTAssertEqual(reloaded.displayColor, HabitColor.teal.color)
    }

    func testPickerOffersAvailableSymbolsAndSixteenColors() {
        XCTAssertEqual(HabitSymbols.all.count, 52)
        XCTAssertEqual(Set(HabitSymbols.all.map(\.name)).count, 52)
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
