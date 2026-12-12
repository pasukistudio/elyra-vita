@testable import Elyra_Vita
import Foundation
import SwiftData
import XCTest

/// Nachbesserung nach Optik 2.0: Auto-Abhaken mit parallelem Aufruf und neuer
/// Planung, gemeinsame Tageszählung und Speicher von vor #114.
@MainActor
final class NachbesserungTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private let calendar = Calendar(identifier: .gregorian)
    /// Mittwoch, 10. Dezember 2025, 14 Uhr.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2025, month: 12, day: 10, hour: 14)) ?? .now
    }

    override func setUpWithError() throws {
        container = try AppModelContainer.make(storeURL: nil, inMemory: true)
        context = ModelContext(container)
    }

    override func tearDownWithError() throws {
        context = nil
        container = nil
    }

    // MARK: - Auto-Abhaken

    /// Liest langsam und liefert je Aufruf den nächsten Wert.
    @MainActor
    private final class SlowReader: HabitHealthReading {
        var stepsPerCall: [Double] = []
        private(set) var calls = 0

        func access(for metric: HabitAutoMetric) async -> HabitHealthAccess { .requested }
        func requestReadAccess(for metric: HabitAutoMetric) async throws {}

        func values(for metrics: Set<HabitAutoMetric>, on day: Date) async -> [HabitAutoMetric: Double] {
            let value = stepsPerCall[min(calls, stepsPerCall.count - 1)]
            calls += 1
            for _ in 0 ..< 5 { await Task.yield() }
            return [.steps: value]
        }
    }

    private func makeWalkHabit() -> Habit {
        let habit = Habit(
            name: "Gehen",
            recurrence: .daily,
            anchorDate: calendar.date(byAdding: .day, value: -30, to: now) ?? now
        )
        habit.autoMetricRaw = HabitAutoMetric.steps.rawValue
        habit.autoTarget = 8000
        context.insert(habit)
        return habit
    }

    func testParallelRefreshDoesNotLoseCompletion() async throws {
        let reader = SlowReader()
        // Erster Lauf liest zu wenig, der angehängte Folgelauf erreicht das Ziel.
        reader.stepsPerCall = [4000, 9000]
        let service = HabitAutoCheckService(reader: reader)
        let habit = makeWalkHabit()
        try context.save()

        async let first = service.refresh(in: context, now: now, calendar: calendar)
        await Task.yield()
        async let second = service.refresh(in: context, now: now, calendar: calendar)
        let (a, b) = await (first, second)

        XCTAssertEqual(reader.calls, 2, "Der parallele Aufruf hängt einen Folgelauf an")
        XCTAssertEqual(a, 1)
        XCTAssertEqual(b, 1, "Der wartende Aufruf sieht den Haken des Folgelaufs")
        let done = try context.fetch(FetchDescriptor<HabitCompletion>()).filter { $0.habitID == habit.id }
        XCTAssertEqual(done.count, 1)
    }

    func testSequentialRefreshRunsOnce() async throws {
        let reader = SlowReader()
        reader.stepsPerCall = [9000]
        let service = HabitAutoCheckService(reader: reader)
        _ = makeWalkHabit()
        try context.save()
        let count = await service.refresh(in: context, now: now, calendar: calendar)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(reader.calls, 1)
    }

    func testRefreshAndRescheduleReschedulesOnlyAfterNewCheck() async throws {
        let reader = SlowReader()
        reader.stepsPerCall = [9000]
        let service = HabitAutoCheckService(reader: reader)
        var rescheduled = 0
        service.reschedule = { _ in rescheduled += 1 }
        _ = makeWalkHabit()
        try context.save()

        let first = await service.refreshAndReschedule(in: context, now: now, calendar: calendar)
        XCTAssertEqual(first, 1)
        XCTAssertEqual(rescheduled, 1)

        // Zweiter Lauf: schon abgehakt, nichts Neues, keine Neuplanung.
        let second = await service.refreshAndReschedule(in: context, now: now, calendar: calendar)
        XCTAssertEqual(second, 0)
        XCTAssertEqual(rescheduled, 1)
    }

    // MARK: - Zählung

    func testSharedProgressCountsOnlyHabitsDueThatDay() {
        let anchor = calendar.date(byAdding: .day, value: -30, to: now) ?? now
        let daily = Habit(name: "Wasser", recurrence: .daily, anchorDate: anchor)
        let weekly = Habit(name: "Laufen", recurrence: .weekly, anchorDate: anchor)
        let monthly = Habit(name: "Putzen", recurrence: .monthly, anchorDate: anchor)
        let otherDay = Habit(name: "Yoga", recurrence: .selectedDays, anchorDate: anchor)
        // 10.12.2025 ist ein Mittwoch; Yoga nur dienstags (Maske siehe Habit).
        otherDay.selectedWeekdaysMask = 0
        let habits = [daily, weekly, monthly, otherDay]
        let completions = [HabitCompletion(habitID: daily.id, day: calendar.startOfDay(for: now))]

        let counted = TodayAgenda.progressHabits(habits, completions: completions, on: now, calendar: calendar)
        XCTAssertFalse(counted.contains { $0.id == weekly.id })
        XCTAssertFalse(counted.contains { $0.id == monthly.id })
        XCTAssertTrue(counted.contains { $0.id == daily.id })

        // Heute (Karte), Erfassen und Planen zählen gleich.
        let summary = CaptureSummary.make(
            water: [], weights: [], habits: habits, completions: completions,
            on: now, waterGoal: 2500, calendar: calendar
        )
        XCTAssertEqual(summary.habitsDue, counted.count)
        XCTAssertEqual(summary.habitsDone, 1)
    }

    // MARK: - Speicher von vor #114

    /// Eingefrorener Stand von `CustomFood` vor #114 (ohne `barcode`).
    enum Pre114 {
        @Model
        final class CustomFood {
            var id: String = UUID().uuidString
            var name: String = ""
            var brand: String = ""
            var unit: String = "g"
            var pieceWeight: Double = 0
            var source: String = "custom"
            var caloriesPer100: Double = 0
            var proteinPer100: Double = 0
            var carbohydratesPer100: Double = 0
            var fatPer100: Double = 0
            var sugarPer100: Double = 0
            var fiberPer100: Double = 0
            var saturatedFatPer100: Double = 0
            var saltPer100: Double = 0
            var createdAt: Date = Date()
            var updatedAt: Date = Date()

            init(name: String) {
                self.name = name
            }
        }
    }

    func testStoreFromBefore114KeepsDataInApp() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("pre114-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("pre114.store")

        // Speicher schreiben: V1-Modelle, aber mit CustomFood ohne barcode.
        let models: [any PersistentModel.Type] = AppSchemaV1.models.map { type in
            type == CustomFood.self ? Pre114.CustomFood.self : type
        }
        let oldSchema = Schema(models)
        let habitID: UUID
        do {
            let old = try ModelContainer(
                for: oldSchema,
                configurations: [ModelConfiguration(schema: oldSchema, url: url, cloudKitDatabase: .none)]
            )
            let oldContext = ModelContext(old)
            let food = Pre114.CustomFood(name: "Haferdrink")
            food.caloriesPer100 = 45
            oldContext.insert(food)
            let habit = AppSchemaV1.Habit(name: "Lesen")
            habitID = habit.id
            oldContext.insert(habit)
            oldContext.insert(WaterEntry(amount: 300))
            try oldContext.save()
        }

        // App-Start: Plan oder Ausweichöffnung müssen den Speicher erhalten.
        let opened = try AppModelContainer.make(storeURL: url, inMemory: false)
        let fresh = ModelContext(opened)
        let foods = try fresh.fetch(FetchDescriptor<CustomFood>())
        XCTAssertEqual(foods.map(\.name), ["Haferdrink"])
        XCTAssertEqual(foods.first?.caloriesPer100, 45)
        XCTAssertEqual(foods.first?.barcode, "")
        XCTAssertEqual(try fresh.fetch(FetchDescriptor<Habit>()).map(\.id), [habitID])
        XCTAssertEqual(try fresh.fetchCount(FetchDescriptor<WaterEntry>()), 1)

        // Zweites Öffnen geht ebenfalls.
        let again = try AppModelContainer.make(storeURL: url, inMemory: false)
        XCTAssertEqual(try ModelContext(again).fetchCount(FetchDescriptor<CustomFood>()), 1)
    }
}
