@testable import Elyra_Vita
import Foundation
import SwiftData
import UserNotifications
import XCTest

@MainActor
final class HabitTests: XCTestCase {
    func testHabitRecurrenceMatchesExpectedDays() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "de_DE")
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 8, day: 31)))
        let wednesday = try XCTUnwrap(calendar.date(byAdding: .day, value: 2, to: monday))
        let tuesday = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: monday))

        let habit = Habit(name: "Spaziergang", recurrence: .selectedDays, anchorDate: monday)
        habit.selectedWeekdaysMask = (1 << (calendar.component(.weekday, from: monday) - 1)) | (1 << (calendar.component(.weekday, from: wednesday) - 1))

        XCTAssertTrue(habit.isDue(on: monday, calendar: calendar))
        XCTAssertTrue(habit.isDue(on: wednesday, calendar: calendar))
        XCTAssertFalse(habit.isDue(on: tuesday, calendar: calendar))
    }

    func testWeeklyHabitUsesFrequencyWithoutFixedWeekday() throws {
        let habit = Habit(name: "Sport", recurrence: .weekly)
        habit.targetCount = 2
        // Wochenanfang, damit beide Tage auch sonntags in derselben Woche liegen.
        let firstDay = try XCTUnwrap(Calendar.current.dateInterval(of: .weekOfYear, for: .now)).start
        let secondDay = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: firstDay))
        XCTAssertTrue(habit.isDue(on: .now, completionDays: []))
        XCTAssertFalse(habit.isDue(on: .now, completionDays: [firstDay, secondDay]))
    }

    func testWeeklyHabitCountsUniqueCompletionDays() throws {
        let habit = Habit(name: "Sport", recurrence: .weekly)
        habit.targetCount = 2
        // Wochenanfang, damit beide Tage auch sonntags in derselben Woche liegen.
        let firstDay = try XCTUnwrap(Calendar.current.dateInterval(of: .weekOfYear, for: .now)).start
        let secondDay = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: firstDay))

        XCTAssertFalse(habit.isDue(on: .now, completionDays: [firstDay, firstDay, secondDay]))
    }

    func testMonthlyHabitUsesFrequencyWithoutFixedDay() {
        let habit = Habit(name: "Großputz", recurrence: .monthly)
        habit.targetCount = 1
        XCTAssertTrue(habit.isDue(on: .now, completionDays: []))
        XCTAssertFalse(habit.isDue(on: .now, completionDays: [.now]))
    }

    func testDailyHabitStreakCountsConsecutiveDays() throws {
        let calendar = Calendar(identifier: .gregorian)
        let today = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 4)))
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: today))
        let twoDaysAgo = try XCTUnwrap(calendar.date(byAdding: .day, value: -2, to: today))
        let habit = Habit(name: "Lesen", recurrence: .daily)

        XCTAssertEqual(habit.currentStreak(on: today, calendar: calendar, completionDays: [today, yesterday, twoDaysAgo]), 3)
        XCTAssertEqual(habit.currentStreak(on: today, calendar: calendar, completionDays: [today, twoDaysAgo]), 1)
    }

    func testFixedWeekdayStreakCountsOnlyScheduledDays() throws {
        let calendar = Calendar(identifier: .gregorian)
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 8, day: 31)))
        let wednesday = try XCTUnwrap(calendar.date(byAdding: .day, value: 2, to: monday))
        let friday = try XCTUnwrap(calendar.date(byAdding: .day, value: 4, to: monday))
        let habit = Habit(name: "Training", recurrence: .selectedDays)
        habit.selectedWeekdaysMask = [monday, wednesday, friday].reduce(0) { mask, day in
            mask | (1 << (calendar.component(.weekday, from: day) - 1))
        }

        XCTAssertEqual(habit.currentStreak(on: friday, calendar: calendar, completionDays: [monday, wednesday, friday]), 3)
    }

    func testWeeklyStreakRequiresCompletedTarget() throws {
        let calendar = Calendar(identifier: .gregorian)
        let currentWeek = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 4)))
        let previousWeekDay = try XCTUnwrap(calendar.date(byAdding: .day, value: -7, to: currentWeek))
        let previousWeekSecondDay = try XCTUnwrap(calendar.date(byAdding: .day, value: -6, to: currentWeek))
        let habit = Habit(name: "Sport", recurrence: .weekly)
        habit.targetCount = 2

        XCTAssertEqual(habit.currentStreak(on: currentWeek, calendar: calendar, completionDays: [previousWeekDay, previousWeekSecondDay]), 1)
    }

    func testHabitStoresReminderAndUpdateTimestamp() {
        let habit = Habit(name: "Wasser", recurrence: .daily)
        let originalUpdatedAt = habit.updatedAt
        habit.update(with: HabitUpdateConfiguration(name: "Wasser trinken", note: "", recurrence: .daily, weekdaysMask: 0, anchorDate: .now, targetCount: 1, preset: .custom, hour: 14, minute: 30))

        XCTAssertEqual(habit.name, "Wasser trinken")
        XCTAssertEqual(habit.reminderHour, 14)
        XCTAssertEqual(habit.reminderMinute, 30)
        XCTAssertGreaterThanOrEqual(habit.updatedAt, originalUpdatedAt)
    }

    func testHabitCompletionIsPersistedAndDeleted() throws {
        let container = try TestStore.inMemory()
        let context = ModelContext(container)
        let habit = Habit(name: "Dehnen")
        context.insert(habit)
        context.insert(HabitCompletion(habitID: habit.id, day: .now))
        try context.save()

        XCTAssertEqual(try context.fetch(FetchDescriptor<HabitCompletion>()).count, 1)
        for completion in try context.fetch(FetchDescriptor<HabitCompletion>()) {
            context.delete(completion)
        }
        try context.save()
        XCTAssertTrue(try context.fetch(FetchDescriptor<HabitCompletion>()).isEmpty)
    }

    /// Eine Regel für alle Wege: höchstens ein Abschluss je Tag, Zurücknehmen löscht alle.
    func testSetDoneKeepsOneCompletionPerDayAndRemovesAll() throws {
        let context = ModelContext(try TestStore.inMemory())
        let habit = Habit(name: "Lesen")
        context.insert(habit)
        let other = Habit(name: "Gehen")
        context.insert(other)
        let day = Date.now
        func all() throws -> [HabitCompletion] { try context.fetch(FetchDescriptor<HabitCompletion>()) }

        XCTAssertTrue(HabitCompletionStore.setDone(true, habit: habit, day: day, completions: try all(), in: context))
        XCTAssertFalse(HabitCompletionStore.setDone(true, habit: habit, day: day, completions: try all(), in: context))
        XCTAssertTrue(HabitCompletionStore.setDone(true, habit: other, day: day, completions: try all(), in: context))
        context.insert(HabitCompletion(habitID: habit.id, day: day))
        XCTAssertEqual(try all().filter { $0.habitID == habit.id }.count, 2)

        XCTAssertTrue(HabitCompletionStore.setDone(false, habit: habit, day: day, completions: try all(), in: context))
        XCTAssertEqual(try all().map(\.habitID), [other.id])
        XCTAssertFalse(HabitCompletionStore.setDone(false, habit: habit, day: day, completions: try all(), in: context))
        XCTAssertEqual(try HabitCompletionStore.completions(of: other.id, in: context).count, 1)
    }

    func testHabitCompletionStoreRemovesDuplicatesAndKeepsOldest() throws {
        let container = try TestStore.inMemory()
        let context = ModelContext(container)
        let habit = Habit(name: "Lesen")
        context.insert(habit)

        let oldest = HabitCompletion(habitID: habit.id, day: .now)
        let duplicate = HabitCompletion(habitID: habit.id, day: .now)
        duplicate.completedAt = oldest.completedAt.addingTimeInterval(60)
        context.insert(oldest)
        context.insert(duplicate)
        try context.save()

        XCTAssertTrue(try HabitCompletionStore.removeDuplicates(in: context))
        try context.save()
        let remaining = try context.fetch(FetchDescriptor<HabitCompletion>())
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining.first?.completedAt, oldest.completedAt)
    }

    func testWeeklyReminderPlanningDoesNotScheduleEveryDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 7)))
        let habit = Habit(name: "Sport", recurrence: .weekly, anchorDate: start)
        habit.targetCount = 2
        let days = (0 ..< 7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        let planned = days.filter {
            HabitNotificationService.shouldSchedule(habit: habit, on: $0, from: start, calendar: calendar, completionDays: [])
        }

        XCTAssertEqual(planned.count, 2)
    }

    func testMonthlyReminderPlanningRespectsCompletedCount() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 1)))
        let habit = Habit(name: "Großputz", recurrence: .monthly, anchorDate: start)
        habit.targetCount = 2
        let completed = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 2)))
        let days = (0 ..< 30).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        let planned = days.filter {
            HabitNotificationService.shouldSchedule(habit: habit, on: $0, from: start, calendar: calendar, completionDays: [completed])
        }

        XCTAssertEqual(planned.count, 1)
    }

    // MARK: - Serie und Startdatum

    func testFixedWeekdayStreakBreaksWhenAScheduledDayWasMissed() throws {
        let calendar = Calendar(identifier: .gregorian)
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 23)))
        let wednesday = try XCTUnwrap(calendar.date(byAdding: .day, value: 2, to: monday))
        let thursday = try XCTUnwrap(calendar.date(byAdding: .day, value: 3, to: monday))
        let habit = Habit(name: "Training", recurrence: .selectedDays)
        habit.selectedWeekdaysMask = (1 << (calendar.component(.weekday, from: monday) - 1))
            | (1 << (calendar.component(.weekday, from: wednesday) - 1))

        // Montag erledigt, Mittwoch verpasst: die Serie ist weg.
        XCTAssertEqual(habit.currentStreak(on: thursday, calendar: calendar, completionDays: [monday]), 0)
        // Heute (Mittwoch) noch offen: die Serie lebt.
        XCTAssertEqual(habit.currentStreak(on: wednesday, calendar: calendar, completionDays: [monday]), 1)
        // Beide erledigt, am Donnerstag zählt sie weiter.
        XCTAssertEqual(habit.currentStreak(on: thursday, calendar: calendar, completionDays: [monday, wednesday]), 2)
    }

    func testHabitIsNotDueBeforeItsStartDate() throws {
        let calendar = Calendar(identifier: .gregorian)
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 20)))
        let before = try XCTUnwrap(calendar.date(byAdding: .day, value: -3, to: start))
        let habit = Habit(name: "Lesen", recurrence: .daily, anchorDate: start)

        XCTAssertFalse(habit.isDue(on: before, calendar: calendar))
        XCTAssertTrue(habit.isDue(on: start, calendar: calendar))
    }

    // MARK: - Erinnerungen

    private func reminderCalendar() throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        return calendar
    }

    func testDailyReminderRepeatsWhenNotYetDone() throws {
        let calendar = try reminderCalendar()
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 6)))
        let habit = Habit(name: "Lesen", recurrence: .daily, anchorDate: start)
        habit.reminderHour = 8

        let requests = HabitNotificationService.requests(for: habit, completionDays: [], startDate: start, calendar: calendar)
        XCTAssertEqual(requests.count, 1)
        XCTAssertTrue((requests[0].request.trigger as? UNCalendarNotificationTrigger)?.repeats == true)
    }

    func testDailyReminderSkipsTodayWhenAlreadyDone() throws {
        let calendar = try reminderCalendar()
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 6)))
        let habit = Habit(name: "Lesen", recurrence: .daily, anchorDate: start)
        habit.reminderHour = 8

        let requests = HabitNotificationService.requests(for: habit, completionDays: [start], startDate: start, calendar: calendar)
        XCTAssertEqual(requests.count, 14)
        XCTAssertTrue(requests.allSatisfy { ($0.request.trigger as? UNCalendarNotificationTrigger)?.repeats == false })
        let first = try XCTUnwrap(requests.map(\.date).min())
        XCTAssertEqual(calendar.component(.day, from: first), 2)
    }

    func testDailyReminderStaysRepeatingWhenDoneAfterItsTime() throws {
        let calendar = try reminderCalendar()
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 20)))
        let habit = Habit(name: "Lesen", recurrence: .daily, anchorDate: start)
        habit.reminderHour = 8

        let requests = HabitNotificationService.requests(for: habit, completionDays: [start], startDate: start, calendar: calendar)
        XCTAssertEqual(requests.count, 1)
    }

    func testWeeklyReminderPlansSeveralUpcomingReminders() throws {
        let calendar = try reminderCalendar()
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 6)))
        let habit = Habit(name: "Sport", recurrence: .weekly, anchorDate: start)
        habit.targetCount = 2

        let requests = HabitNotificationService.requests(for: habit, completionDays: [], startDate: start, calendar: calendar)
        XCTAssertEqual(requests.count, 6)
        XCTAssertEqual(Set(requests.map(\.request.identifier)).count, 6)
    }

    // MARK: - Einkaufsliste

    func testShoppingItemsKeepAConsistentOrder() {
        let older = ShoppingListItem(listID: UUID(), name: "A", sortOrder: 1)
        let newer = ShoppingListItem(listID: older.listID, name: "B", sortOrder: 0)
        newer.createdAt = older.createdAt.addingTimeInterval(60)
        let items = [older, newer]

        // Die eigene Sortierung gewinnt, auch wenn das Anlegedatum dagegen spricht.
        XCTAssertEqual(items.sorted(by: ShoppingListItem.isInDisplayOrder).map(\.name), ["B", "A"])
        XCTAssertFalse(ShoppingListItem.isInDisplayOrder(older, older))
    }
}

@MainActor
final class HabitNotificationActionTests: XCTestCase {
    private func makeContainer() throws -> ModelContainer {
        return try TestStore.inMemory()
    }

    func testDoneCreatesCompletionForToday() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let habit = Habit(name: "Lesen")
        context.insert(habit)
        try context.save()

        let outcome = await HabitNotificationActionHandler.handle(
            actionIdentifier: HabitNotificationAction.done,
            habitID: habit.id.uuidString,
            title: "Gewohnheit fällig",
            body: "Lesen",
            notificationIdentifier: "test-done",
            makeContainer: { container },
            reschedule: { _ in }
        )

        XCTAssertEqual(outcome, .completed)
        let completions = try ModelContext(container).fetch(FetchDescriptor<HabitCompletion>())
        XCTAssertEqual(completions.count, 1)
        XCTAssertEqual(completions.first?.habitID, habit.id)
        XCTAssertTrue(Calendar.current.isDateInToday(try XCTUnwrap(completions.first).day))
    }

    func testDoneTwiceDoesNotCreateDuplicate() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let habit = Habit(name: "Lesen")
        context.insert(habit)
        try context.save()

        for _ in 0 ..< 2 {
            _ = await HabitNotificationActionHandler.handle(
                actionIdentifier: HabitNotificationAction.done,
                habitID: habit.id.uuidString,
                title: "",
                body: "",
                notificationIdentifier: "test-twice",
                makeContainer: { container },
                reschedule: { _ in }
            )
        }
        let count = try ModelContext(container).fetchCount(FetchDescriptor<HabitCompletion>())
        XCTAssertEqual(count, 1)
    }

    func testDoneAfterManualCompletionIsReportedAsAlreadyDone() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let habit = Habit(name: "Lesen")
        context.insert(habit)
        context.insert(HabitCompletion(habitID: habit.id, day: .now))
        try context.save()

        let outcome = try HabitNotificationActionHandler.complete(habitID: habit.id, in: context, now: .now)
        XCTAssertEqual(outcome, .alreadyCompleted)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<HabitCompletion>()), 1)
    }

    func testDoneForDeletedHabitIsIgnored() async throws {
        let container = try makeContainer()
        let outcome = await HabitNotificationActionHandler.handle(
            actionIdentifier: HabitNotificationAction.done,
            habitID: UUID().uuidString,
            title: "",
            body: "",
            notificationIdentifier: "test-deleted",
            makeContainer: { container },
            reschedule: { _ in }
        )
        XCTAssertEqual(outcome, .habitMissing)
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<HabitCompletion>()), 0)
    }

    func testDoneForArchivedHabitIsIgnored() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let habit = Habit(name: "Alt")
        habit.isArchived = true
        context.insert(habit)
        try context.save()
        XCTAssertEqual(
            try HabitNotificationActionHandler.complete(habitID: habit.id, in: context, now: .now),
            .habitMissing
        )
    }

    func testSnoozeRequestFiresOnceInTenMinutes() throws {
        let id = UUID().uuidString
        let request = HabitNotificationActionHandler.snoozeRequest(idText: id, title: "Gewohnheit fällig", body: "Lesen")
        let trigger = try XCTUnwrap(request.trigger as? UNTimeIntervalNotificationTrigger)
        XCTAssertEqual(trigger.timeInterval, 600)
        XCTAssertFalse(trigger.repeats)
        XCTAssertFalse(request.identifier.hasPrefix("habit-"))
        XCTAssertEqual(request.content.categoryIdentifier, HabitNotificationAction.categoryIdentifier)
        XCTAssertEqual(request.content.userInfo[HabitNotificationAction.habitIDKey] as? String, id)
        XCTAssertEqual(request.content.body, "Lesen")
    }

    func testSnoozeActionNeedsNoStore() async {
        let id = UUID().uuidString
        defer {
            UNUserNotificationCenter.current()
                .removePendingNotificationRequests(withIdentifiers: [HabitNotificationAction.snoozePrefix + id])
        }
        let outcome = await HabitNotificationActionHandler.handle(
            actionIdentifier: HabitNotificationAction.snooze,
            habitID: id,
            title: "", body: "",
            notificationIdentifier: "x",
            makeContainer: { throw CocoaError(.fileNoSuchFile) }
        )
        XCTAssertEqual(outcome, .snoozed)
    }

    func testReminderContentCarriesCategoryAndHabitID() throws {
        let habit = Habit(name: "Lesen")
        let requests = HabitNotificationService.requests(
            for: habit, completionDays: [], startDate: .now, calendar: .current
        )
        let content = try XCTUnwrap(requests.first).request.content
        XCTAssertEqual(content.categoryIdentifier, HabitNotificationAction.categoryIdentifier)
        XCTAssertEqual(content.userInfo[HabitNotificationAction.habitIDKey] as? String, habit.id.uuidString)
    }
}
