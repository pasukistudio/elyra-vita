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
}
