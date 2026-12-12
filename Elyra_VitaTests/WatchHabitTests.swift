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

    func testStateCarriesSymbolAndColor() throws {
        let context = try makeContext()
        let own = Habit(name: "Lesen", recurrence: .daily, anchorDate: .now.addingTimeInterval(-86400))
        own.symbolName = "book.fill"
        own.colorName = "purple"
        own.sortOrder = 0
        let plain = Habit(name: "Zähne", recurrence: .daily, anchorDate: .now.addingTimeInterval(-86400))
        plain.sortOrder = 1
        context.insert(own)
        context.insert(plain)
        try context.save()

        let items = WatchHabitIntake.todayState(in: context).items
        XCTAssertEqual(items.first?.symbolName, "book.fill")
        XCTAssertEqual(items.first?.colorName, "purple")
        // Ohne Wahl: Symbol nach Tageszeit wie auf dem iPhone, keine Farbe.
        XCTAssertEqual(items.last?.symbolName, plain.displaySymbol)
        XCTAssertNil(items.last?.colorName)
    }

    func testStateCountsLikeTodayAgenda() throws {
        let context = try makeContext()
        let calendar = Calendar.current
        let now = Date.now
        let past = now.addingTimeInterval(-14 * 86400)
        let today = calendar.component(.weekday, from: now)

        let daily = Habit(name: "Täglich", recurrence: .daily, anchorDate: past)
        let todayOnly = Habit(name: "Heute", recurrence: .selectedDays, anchorDate: past)
        todayOnly.selectedWeekdaysMask = 1 << (today - 1)
        let otherDay = Habit(name: "Anderer Tag", recurrence: .selectedDays, anchorDate: past)
        otherDay.selectedWeekdaysMask = 1 << (today % 7)
        // Nicht mehr geplant, aber heute schon abgehakt: bleibt wie auf dem iPhone stehen.
        let doneAnyway = Habit(name: "Trotzdem erledigt", recurrence: .selectedDays, anchorDate: past)
        doneAnyway.selectedWeekdaysMask = 1 << (today % 7)
        let monthly = Habit(name: "Monatsziel", recurrence: .monthly, anchorDate: past)
        let archived = Habit(name: "Archiv", recurrence: .daily, anchorDate: past)
        archived.isArchived = true
        let habits = [daily, todayOnly, otherDay, doneAnyway, monthly, archived]
        habits.forEach(context.insert)
        context.insert(HabitCompletion(habitID: doneAnyway.id, day: now))
        try context.save()

        let completions = try context.fetch(FetchDescriptor<HabitCompletion>())
        let expected = TodayAgenda.progressHabits(habits, completions: completions, on: now)
        let items = WatchHabitIntake.todayState(in: context, now: now).items
        XCTAssertEqual(items.map(\.id), expected.map(\.id))
        XCTAssertEqual(Set(items.map(\.name)), ["Täglich", "Heute", "Trotzdem erledigt"])
        XCTAssertEqual(items.filter(\.isDone).map(\.name), ["Trotzdem erledigt"])
    }

    func testOlderStateWithoutNewFieldsStillDecodes() throws {
        let json = """
        {"day":"2026-12-12T00:00:00Z","items":[{"id":"\(UUID().uuidString)","name":"Lesen","isDone":false}]}
        """
        let context = [WatchHabitMessage.stateKey: Data(json.utf8)]
        let state = try XCTUnwrap(WatchHabitMessage.state(from: context))
        XCTAssertNil(state.items.first?.symbolName)
        XCTAssertNil(state.items.first?.colorName)
    }
}
