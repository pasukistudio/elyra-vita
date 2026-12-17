import Foundation
import SwiftData
import XCTest
@testable import Elyra_Vita

@MainActor
final class WatchHabitTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let container = try TestStore.inMemory()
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

    func testStateCarriesMinutesAndPlanForTomorrow() throws {
        let context = try makeContext()
        let calendar = Calendar.current
        let now = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: .now)!
        let reading = Habit(name: "Lesen", recurrence: .daily, anchorDate: now.addingTimeInterval(-86400))
        reading.timePreset = .evening
        let journal = Habit(name: "Tagebuch", recurrence: .daily, anchorDate: now.addingTimeInterval(-86400))
        journal.timePreset = .noReminder
        [reading, journal].forEach(context.insert)
        context.insert(HabitCompletion(habitID: reading.id, day: now))
        try context.save()

        let state = WatchHabitIntake.todayState(in: context, now: now)
        XCTAssertEqual(state.items.map(\.minutes), [20 * 60, nil])
        XCTAssertEqual(state.items.map(\.isDone), [true, false])
        let tomorrow = try XCTUnwrap(state.nextState)
        XCTAssertEqual(tomorrow.day, calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)))
        // Morgen ist noch nichts erledigt.
        XCTAssertEqual(tomorrow.items.map(\.isDone), [false, false])

        let afterMidnight = try XCTUnwrap(calendar.date(byAdding: .hour, value: 16, to: now))
        XCTAssertEqual(state.resolved(on: now), state)
        XCTAssertEqual(state.resolved(on: afterMidnight), tomorrow)
        XCTAssertNil(state.resolved(on: afterMidnight.addingTimeInterval(86400)))
    }

    func testOlderStateWithoutPlanStillDecodes() throws {
        let json = #"{"day":"2027-01-08T00:00:00Z","items":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Lesen","isDone":false,"time":"08:00"}]}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let state = try decoder.decode(WatchHabitState.self, from: Data(json.utf8))
        XCTAssertNil(state.nextState)
        XCTAssertNil(state.items.first?.minutes)
        XCTAssertEqual(state.items.first?.clockMinutes, 8 * 60)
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

    func testPendingChangeOfAnotherDayIsKeptButNotShown() throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now).addingTimeInterval(12 * 3600)
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: today))
        let habitID = UUID()
        let request = WatchHabitRequest(habitID: habitID, day: yesterday, isDone: true)
        let pending = PendingHabit(request: request, sentAt: yesterday)
        let state = WatchHabitState(
            day: calendar.startOfDay(for: today),
            items: [WatchHabitItem(id: habitID, name: "Lesen", isDone: false)]
        )

        // Nicht als heute erledigt, vom neuen Stand unberührt, kein Nachsenden.
        XCTAssertEqual(WatchHabitQueue.merged(state, with: [pending]).map(\.isDone), [false])
        XCTAssertEqual(WatchHabitQueue.removingConfirmed(by: state, from: [pending]), [pending])
        XCTAssertFalse(WatchHabitQueue.isDue(pending, now: today))
        XCTAssertTrue(WatchHabitQueue.isDue(PendingHabit(request: request, sentAt: nil), now: today))

        // Bleibt, solange das System sie noch zustellt; danach ist sie erledigt.
        XCTAssertEqual(
            WatchHabitQueue.removingDelivered(from: [pending], outstanding: [request.id], now: today), [pending]
        )
        XCTAssertTrue(WatchHabitQueue.removingDelivered(from: [pending], outstanding: [], now: today).isEmpty)

        // Heute abhaken verdrängt die gestrige Änderung nicht.
        let todays = WatchHabitRequest(habitID: habitID, day: today, isDone: true)
        let queue = WatchHabitQueue.adding(todays, to: [pending])
        XCTAssertEqual(queue.map(\.id), [request.id, todays.id])
        XCTAssertEqual(WatchHabitQueue.merged(state, with: queue).map(\.isDone), [true])

        // Fehlgeschlagene Zustellung wird nachgeholt, auch wenn schon entfernt.
        XCTAssertEqual(
            WatchHabitQueue.requeueing(request, in: [], now: today), [PendingHabit(request: request, sentAt: nil)]
        )
        XCTAssertNil(WatchHabitQueue.requeueing(request, in: [pending], now: today).first?.sentAt)
    }

    func testPendingChangeOfTodayIsConfirmedAndResent() {
        let now = Calendar.current.startOfDay(for: .now).addingTimeInterval(12 * 3600)
        let habitID = UUID()
        let request = WatchHabitRequest(habitID: habitID, day: now, isDone: true)
        let pending = PendingHabit(request: request, sentAt: now)
        let done = WatchHabitState(
            day: Calendar.current.startOfDay(for: now),
            items: [WatchHabitItem(id: habitID, name: "Lesen", isDone: true)]
        )

        XCTAssertTrue(WatchHabitQueue.removingConfirmed(by: done, from: [pending]).isEmpty)
        XCTAssertFalse(WatchHabitQueue.isDue(pending, now: now.addingTimeInterval(299)))
        XCTAssertTrue(WatchHabitQueue.isDue(pending, now: now.addingTimeInterval(300)))
        XCTAssertEqual(WatchHabitQueue.removingDelivered(from: [pending], outstanding: [], now: now), [pending])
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
