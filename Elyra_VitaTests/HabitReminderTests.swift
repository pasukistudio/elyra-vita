import Foundation
import Testing
@testable import Elyra_Vita

@MainActor
struct HabitReminderTests {
    @Test func habitWithoutReminderSchedulesNothing() {
        let habit = Habit(name: "Lesen", recurrence: .daily, anchorDate: .now)
        habit.timePreset = .noReminder
        let requests = HabitNotificationService.requests(
            for: habit, completionDays: [], startDate: .now, calendar: .current
        )
        #expect(requests.isEmpty)
        #expect(!habit.hasReminder)
    }

    @Test func habitWithReminderSchedulesRequests() {
        let habit = Habit(name: "Lesen", recurrence: .daily, anchorDate: .now)
        let requests = HabitNotificationService.requests(
            for: habit, completionDays: [], startDate: .now, calendar: .current
        )
        #expect(!requests.isEmpty)
    }

    @Test func deliveredReminderOfDoneHabitIsRemoved() {
        let calendar = Calendar.current
        let doneHabit = UUID()
        let otherHabit = UUID()
        let morning = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: .now) ?? .now
        let yesterday = calendar.date(byAdding: .day, value: -1, to: morning) ?? morning
        let completions = [HabitCompletion(habitID: doneHabit, day: morning)]
        let delivered = [
            HabitNotificationService.DeliveredReminder(identifier: "a", habitID: doneHabit.uuidString, date: morning),
            HabitNotificationService.DeliveredReminder(identifier: "b", habitID: otherHabit.uuidString, date: morning),
            HabitNotificationService.DeliveredReminder(identifier: "c", habitID: doneHabit.uuidString, date: yesterday),
            HabitNotificationService.DeliveredReminder(identifier: "d", habitID: nil, date: morning)
        ]
        let remove = HabitNotificationService.deliveredToRemove(delivered, completions: completions, calendar: calendar)
        #expect(remove == ["a"])
    }
}
