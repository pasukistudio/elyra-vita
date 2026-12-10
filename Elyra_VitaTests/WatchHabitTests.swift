import Foundation
import SwiftData
import XCTest
@testable import Elyra_Vita

@MainActor
final class WatchHabitTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let schema = Schema([Habit.self, HabitCompletion.self])
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    func testStateListsDailyHabitsOnly() throws {
        let context = try makeContext()
        let daily = Habit(name: "Lesen", recurrence: .daily, anchorDate: .now.addingTimeInterval(-86400))
        let weekly = Habit(name: "Laufen", recurrence: .weekly, anchorDate: .now.addingTimeInterval(-86400))
        context.insert(daily)
        context.insert(weekly)
        try context.save()

        let state = WatchHabitIntake.todayState(in: context)
        XCTAssertEqual(state.items.map(\.name), ["Lesen"])
        XCTAssertEqual(state.items.first?.isDone, false)
    }

    func testApplyMarksDoneAndIsIdempotent() throws {
        let context = try makeContext()
        let habit = Habit(name: "Lesen", recurrence: .daily, anchorDate: .now.addingTimeInterval(-86400))
        context.insert(habit)
        try context.save()

        let request = WatchHabitRequest(habitID: habit.id, day: .now, isDone: true)
        XCTAssertTrue(WatchHabitIntake.apply(request, in: context))
        XCTAssertTrue(WatchHabitIntake.apply(request, in: context))
        let completions = try context.fetch(FetchDescriptor<HabitCompletion>())
        XCTAssertEqual(completions.count, 1)
        XCTAssertEqual(WatchHabitIntake.todayState(in: context).items.first?.isDone, true)
    }

    func testApplyUndoRemovesCompletion() throws {
        let context = try makeContext()
        let habit = Habit(name: "Lesen", recurrence: .daily, anchorDate: .now.addingTimeInterval(-86400))
        context.insert(habit)
        context.insert(HabitCompletion(habitID: habit.id, day: .now))
        try context.save()

        let request = WatchHabitRequest(habitID: habit.id, day: .now, isDone: false)
        XCTAssertTrue(WatchHabitIntake.apply(request, in: context))
        XCTAssertTrue(try context.fetch(FetchDescriptor<HabitCompletion>()).isEmpty)
    }

    func testUnknownHabitIsRejected() throws {
        let context = try makeContext()
        let request = WatchHabitRequest(habitID: UUID(), day: .now, isDone: true)
        XCTAssertFalse(WatchHabitIntake.apply(request, in: context))
    }
}
