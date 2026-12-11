@testable import Elyra_Vita
import Foundation
import SwiftData
import UserNotifications
import XCTest

/// Neue Planung (Schema V3): Uhrzeit je Wochentag, fester oder letzter Tag im
/// Monat, und dass bestehende Gewohnheiten sich unverändert verhalten.
@MainActor
final class HabitScheduleTests: XCTestCase {
    // Wochentage wie `Calendar`: 1 = Sonntag.
    private let sunday = 1, monday = 2, tuesday = 3, wednesday = 4, thursday = 5, friday = 6, saturday = 7

    private func berlin() throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        calendar.locale = Locale(identifier: "de_DE")
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(_ calendar: Calendar, _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)))
    }

    private func mask(_ weekdays: [Int]) -> Int {
        weekdays.reduce(0) { $0 | (1 << ($1 - 1)) }
    }

    /// Mo bis Do 15:00, Fr 13:00.
    private func workHabit(anchor: Date = .distantPast) -> Habit {
        let habit = Habit(name: "Stunden schreiben", recurrence: .selectedDays, anchorDate: anchor)
        habit.timePreset = .custom
        habit.reminderHour = 15
        habit.reminderMinute = 0
        habit.selectedWeekdaysMask = mask([monday, tuesday, wednesday, thursday, friday])
        habit.weekdayTimesRaw = Habit.encodeWeekdayTimes([friday: 13 * 60], defaultMinutes: 15 * 60)
        return habit
    }

    private func monthHabit(day: Int, anchor: Date = .distantPast) -> Habit {
        let habit = Habit(name: "Miete prüfen", recurrence: .monthDay, anchorDate: anchor)
        habit.monthDay = day
        habit.timePreset = .custom
        habit.reminderHour = 9
        return habit
    }

    // MARK: - Uhrzeit je Wochentag

    func testWeekdayTimesRoundTripAndIgnoreInvalidEntries() {
        let raw = Habit.encodeWeekdayTimes([friday: 13 * 60, monday: 15 * 60, 9: 60, sunday: 7 * 60 + 5], defaultMinutes: 15 * 60)
        // Gleich wie die gemeinsame Uhrzeit (Montag) und ungültige Tage werden nicht gespeichert.
        XCTAssertEqual(raw, "1=07:05,6=13:00")
        XCTAssertEqual(Habit.parseWeekdayTimes(raw), [sunday: 7 * 60 + 5, friday: 13 * 60])
        XCTAssertEqual(Habit.parseWeekdayTimes("x,8=10:00,3=25:00,4=10:61,5=9:30, 2 =8:00"), [thursday: 9 * 60 + 30, monday: 8 * 60])
        XCTAssertEqual(Habit.parseWeekdayTimes(""), [:])
    }

    func testTimeForWeekdayUsesOwnTimeOrDefault() {
        let habit = workHabit()
        XCTAssertEqual(habit.time(for: monday), DateComponents(hour: 15, minute: 0))
        XCTAssertEqual(habit.time(for: friday), DateComponents(hour: 13, minute: 0))
        XCTAssertTrue(habit.hasPerDayTimes)
    }

    func testOwnTimesOnlyApplyToFixedWeekdays() {
        let habit = workHabit()
        habit.recurrence = .daily
        XCTAssertEqual(habit.time(for: friday), DateComponents(hour: 15, minute: 0))
        XCTAssertFalse(habit.hasPerDayTimes)
    }

    func testExistingHabitWithoutOwnTimesKeepsItsTime() {
        let habit = Habit(name: "Yoga", recurrence: .selectedDays)
        habit.reminderHour = 7
        habit.reminderMinute = 30
        habit.selectedWeekdaysMask = mask([monday, wednesday])
        for weekday in 1 ... 7 {
            XCTAssertEqual(habit.time(for: weekday), DateComponents(hour: 7, minute: 30))
        }
        XCTAssertFalse(habit.hasPerDayTimes)
        XCTAssertEqual(habit.monthDay, 0)
        XCTAssertEqual(habit.weekdayTimesRaw, "")
    }

    func testScheduleTextGroupsDaysByTime() throws {
        let calendar = try berlin()
        let text = Habit.weekdayScheduleText(
            weekdays: [friday, monday, tuesday, wednesday, thursday],
            minutes: { $0 == self.friday ? 13 * 60 : 15 * 60 },
            showsTime: true,
            calendar: calendar
        )
        XCTAssertEqual(text, "Mo–Do \(Habit.timeText(minutes: 15 * 60)) · Fr \(Habit.timeText(minutes: 13 * 60))")
        XCTAssertEqual(Habit.weekdayRangeText([monday, wednesday], calendar: calendar), "Mo, Mi")
        XCTAssertEqual(Habit.weekdayRangeText([saturday, sunday], calendar: calendar), "Sa, So")
        XCTAssertEqual(Habit.weekdayRangeText([friday, saturday, sunday], calendar: calendar), "Fr–So")
        XCTAssertEqual(
            Habit.weekdayScheduleText(weekdays: [monday, friday], minutes: { _ in 0 }, showsTime: false, calendar: calendar),
            "Mo, Fr"
        )
    }

    func testSortingUsesTimeOfThatDay() throws {
        let calendar = try berlin()
        let work = workHabit()
        let walk = Habit(name: "Spaziergang", recurrence: .daily)
        walk.timePreset = .custom
        walk.reminderHour = 14
        let mondayDate = try date(calendar, 2027, 1, 4) // Montag
        let fridayDate = try date(calendar, 2027, 1, 8) // Freitag
        XCTAssertTrue(walk.isBeforeByTime(work, on: mondayDate, calendar: calendar))
        XCTAssertTrue(work.isBeforeByTime(walk, on: fridayDate, calendar: calendar))
        XCTAssertEqual(work.reminderTimeOrNil(on: fridayDate, calendar: calendar), Habit.timeText(minutes: 13 * 60))
        XCTAssertEqual(work.reminderTimeOrNil(on: mondayDate, calendar: calendar), Habit.timeText(minutes: 15 * 60))
    }

    func testUpdateStoresOnlyDeviatingTimesOfSelectedDays() {
        let habit = Habit(name: "Test")
        habit.update(with: HabitUpdateConfiguration(
            name: "Test", note: "", recurrence: .selectedDays,
            weekdaysMask: mask([monday, friday]), anchorDate: .now, targetCount: 1,
            preset: .custom, hour: 15, minute: 0,
            weekdayTimes: [monday: 15 * 60, friday: 13 * 60, saturday: 10 * 60]
        ))
        XCTAssertEqual(habit.weekdayTimesRaw, "6=13:00")

        // Wechsel zu täglich: eigene Uhrzeiten fallen weg.
        habit.update(with: HabitUpdateConfiguration(
            name: "Test", note: "", recurrence: .daily, weekdaysMask: 0, anchorDate: .now,
            targetCount: 1, preset: .custom, hour: 15, minute: 0, weekdayTimes: [friday: 13 * 60]
        ))
        XCTAssertEqual(habit.weekdayTimesRaw, "")

        habit.update(with: HabitUpdateConfiguration(
            name: "Test", note: "", recurrence: .monthDay, weekdaysMask: 0, anchorDate: .now,
            targetCount: 1, preset: .custom, hour: 9, minute: 0, monthDay: 45
        ))
        XCTAssertEqual(habit.recurrence, .monthDay)
        XCTAssertEqual(habit.monthDay, 31)
    }

    // MARK: - Erinnerungen je Wochentag

    func testWeekdayRemindersUseOwnTimePerDay() throws {
        let calendar = try berlin()
        let start = try date(calendar, 2027, 1, 4, 6)
        let requests = HabitNotificationService.requests(
            for: workHabit(), completionDays: [], startDate: start, calendar: calendar
        )
        XCTAssertEqual(requests.count, 5)
        let byWeekday = Dictionary(uniqueKeysWithValues: requests.compactMap { item -> (Int, Int)? in
            guard let trigger = item.request.trigger as? UNCalendarNotificationTrigger,
                  let weekday = trigger.dateComponents.weekday,
                  let hour = trigger.dateComponents.hour else { return nil }
            XCTAssertTrue(trigger.repeats)
            return (weekday, hour)
        })
        XCTAssertEqual(byWeekday, [monday: 15, tuesday: 15, wednesday: 15, thursday: 15, friday: 13])
    }

    func testWeekdayDoneTodayPlansOneOffsWithOwnTimesAcrossWeekChange() throws {
        let calendar = try berlin()
        // Freitag, 8. Januar 2027, 10 Uhr; heute vor 13 Uhr erledigt.
        let start = try date(calendar, 2027, 1, 8, 10)
        let requests = HabitNotificationService.requests(
            for: workHabit(), completionDays: [start], startDate: start, calendar: calendar
        )
        let dates = requests.map(\.date).sorted()
        // 14 Tage voraus ohne heute: 10 Werktage.
        XCTAssertEqual(dates.count, 10)
        XCTAssertFalse(dates.contains { calendar.isDate($0, inSameDayAs: start) })
        // Nach dem Wochenwechsel: Montag 15 Uhr, Freitag 13 Uhr.
        XCTAssertEqual(calendar.dateComponents([.day, .hour], from: dates[0]), DateComponents(day: 11, hour: 15))
        let nextFriday = try XCTUnwrap(dates.first { calendar.component(.day, from: $0) == 15 })
        XCTAssertEqual(calendar.component(.hour, from: nextFriday), 13)
    }

    func testFridayDoneAfterItsOwnTimeKeepsRepeatingReminders() throws {
        let calendar = try berlin()
        // Freitag 14 Uhr: die 13-Uhr-Erinnerung ist schon vorbei.
        let start = try date(calendar, 2027, 1, 8, 14)
        let requests = HabitNotificationService.requests(
            for: workHabit(), completionDays: [start], startDate: start, calendar: calendar
        )
        XCTAssertEqual(requests.count, 5)
        XCTAssertTrue(requests.allSatisfy { ($0.request.trigger as? UNCalendarNotificationTrigger)?.repeats == true })
    }

    func testReminderTimeStaysOnDaylightSavingDays() throws {
        let calendar = try berlin()
        let habit = workHabit()
        habit.selectedWeekdaysMask = mask([sunday, monday])
        habit.weekdayTimesRaw = Habit.encodeWeekdayTimes([sunday: 9 * 60 + 30], defaultMinutes: 15 * 60)
        // Sommerzeit beginnt am Sonntag, 28. März 2027; Winterzeit am 31. Oktober 2027.
        for day in [try date(calendar, 2027, 3, 28), try date(calendar, 2027, 10, 31)] {
            let fire = try XCTUnwrap(HabitNotificationService.fireDate(for: habit, on: day, calendar: calendar))
            XCTAssertEqual(calendar.dateComponents([.day, .hour, .minute], from: fire),
                           DateComponents(day: calendar.component(.day, from: day), hour: 9, minute: 30))
        }
        // Am Samstag davor erledigt: die einzelnen Erinnerungen danach behalten ihre Uhrzeit.
        let saturdayDate = try date(calendar, 2027, 3, 27, 8)
        habit.selectedWeekdaysMask = mask([saturday, sunday, monday])
        let requests = HabitNotificationService.requests(
            for: habit, completionDays: [saturdayDate], startDate: saturdayDate, calendar: calendar
        )
        let sundayFire = try XCTUnwrap(requests.map(\.date).min())
        XCTAssertEqual(calendar.dateComponents([.day, .hour, .minute], from: sundayFire), DateComponents(day: 28, hour: 9, minute: 30))
    }

    // MARK: - Fester Tag im Monat

    func testFixedMonthDayIsDueOnlyOnThatDay() throws {
        let calendar = try berlin()
        let habit = monthHabit(day: 15)
        XCTAssertTrue(habit.isDue(on: try date(calendar, 2027, 2, 15), calendar: calendar))
        XCTAssertFalse(habit.isDue(on: try date(calendar, 2027, 2, 14), calendar: calendar))
        XCTAssertFalse(habit.isDue(on: try date(calendar, 2027, 2, 16), calendar: calendar))
    }

    func testDay31FallsOnLastDayInShortMonths() throws {
        let calendar = try berlin()
        let habit = monthHabit(day: 31)
        XCTAssertTrue(habit.isDue(on: try date(calendar, 2027, 1, 31), calendar: calendar))
        XCTAssertFalse(habit.isDue(on: try date(calendar, 2027, 1, 30), calendar: calendar))
        XCTAssertTrue(habit.isDue(on: try date(calendar, 2027, 2, 28), calendar: calendar))
        XCTAssertFalse(habit.isDue(on: try date(calendar, 2028, 2, 28), calendar: calendar)) // Schaltjahr
        XCTAssertTrue(habit.isDue(on: try date(calendar, 2028, 2, 29), calendar: calendar))
        XCTAssertTrue(habit.isDue(on: try date(calendar, 2027, 4, 30), calendar: calendar))

        let day30 = monthHabit(day: 30)
        XCTAssertTrue(day30.isDue(on: try date(calendar, 2027, 2, 28), calendar: calendar))
        XCTAssertTrue(day30.isDue(on: try date(calendar, 2027, 3, 30), calendar: calendar))
        XCTAssertFalse(day30.isDue(on: try date(calendar, 2027, 3, 31), calendar: calendar))
    }

    func testLastDayOfMonth() throws {
        let calendar = try berlin()
        let habit = monthHabit(day: 0)
        XCTAssertEqual(habit.monthDayText, "Am Monatsende")
        for (year, month, last) in [(2027, 1, 31), (2027, 2, 28), (2028, 2, 29), (2027, 4, 30), (2027, 12, 31)] {
            XCTAssertTrue(habit.isDue(on: try date(calendar, year, month, last), calendar: calendar), "\(month)/\(year)")
            XCTAssertFalse(habit.isDue(on: try date(calendar, year, month, last - 1), calendar: calendar))
        }
    }

    func testMonthDayIsNotDueBeforeStartDate() throws {
        let calendar = try berlin()
        let habit = monthHabit(day: 10, anchor: try date(calendar, 2027, 3, 12))
        XCTAssertFalse(habit.isDue(on: try date(calendar, 2027, 3, 10), calendar: calendar))
        XCTAssertTrue(habit.isDue(on: try date(calendar, 2027, 4, 10), calendar: calendar))
    }

    func testMonthDayStreakCountsMonthsAndBreaksOnMiss() throws {
        let calendar = try berlin()
        let habit = monthHabit(day: 0)
        let jan = try date(calendar, 2027, 1, 31)
        let feb = try date(calendar, 2027, 2, 28)
        let mar = try date(calendar, 2027, 3, 31)
        XCTAssertEqual(habit.currentStreak(on: mar, calendar: calendar, completionDays: [jan, feb, mar]), 3)
        // Heute (31. März) noch offen: die Serie lebt.
        XCTAssertEqual(habit.currentStreak(on: mar, calendar: calendar, completionDays: [jan, feb]), 2)
        // Februar verpasst: am 15. April zählt nur der März.
        XCTAssertEqual(habit.currentStreak(on: try date(calendar, 2027, 4, 15), calendar: calendar, completionDays: [jan, mar]), 1)
    }

    func testMonthDayHasNoPeriodGoalAndCountsAsFixedDay() throws {
        let calendar = try berlin()
        let habit = monthHabit(day: 15)
        XCTAssertNil(HabitProgress.period(for: habit, on: try date(calendar, 2027, 2, 15), completionDays: [], calendar: calendar))
        XCTAssertTrue(habit.hasFixedDays)
        XCTAssertFalse(Habit(name: "x", recurrence: .weekly).hasFixedDays)
        XCTAssertFalse(Habit(name: "x", recurrence: .monthly).hasFixedDays)
    }

    func testTodayAgendaShowsMonthDayOnlyOnItsDay() throws {
        let calendar = try berlin()
        let habit = monthHabit(day: 0)
        XCTAssertEqual(TodayAgenda.dueHabits([habit], completions: [], on: try date(calendar, 2027, 2, 28, 12), calendar: calendar).count, 1)
        XCTAssertTrue(TodayAgenda.dueHabits([habit], completions: [], on: try date(calendar, 2027, 2, 27, 12), calendar: calendar).isEmpty)
    }

    // MARK: - Erinnerungen am festen Monatstag

    func testMonthDayUpTo28RepeatsMonthly() throws {
        let calendar = try berlin()
        let requests = HabitNotificationService.requests(
            for: monthHabit(day: 15), completionDays: [], startDate: try date(calendar, 2027, 1, 10, 8), calendar: calendar
        )
        XCTAssertEqual(requests.count, 1)
        let trigger = try XCTUnwrap(requests.first?.request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertTrue(trigger.repeats)
        XCTAssertEqual(trigger.dateComponents.day, 15)
        XCTAssertEqual(trigger.dateComponents.hour, 9)
    }

    func testDay31PlansOneOffsOnLastDays() throws {
        let calendar = try berlin()
        let requests = HabitNotificationService.requests(
            for: monthHabit(day: 31), completionDays: [], startDate: try date(calendar, 2027, 1, 10, 8), calendar: calendar
        )
        let days = requests.map(\.date).sorted().map { calendar.dateComponents([.month, .day, .hour], from: $0) }
        XCTAssertEqual(days, [
            DateComponents(month: 1, day: 31, hour: 9),
            DateComponents(month: 2, day: 28, hour: 9),
            DateComponents(month: 3, day: 31, hour: 9),
            DateComponents(month: 4, day: 30, hour: 9),
        ])
        XCTAssertTrue(requests.allSatisfy { ($0.request.trigger as? UNCalendarNotificationTrigger)?.repeats == false })
        XCTAssertEqual(Set(requests.map(\.request.identifier)).count, 4)
    }

    func testLastDayInLeapYearAndDoneTodaySkipsToday() throws {
        let calendar = try berlin()
        let start = try date(calendar, 2028, 2, 29, 7)
        let requests = HabitNotificationService.requests(
            for: monthHabit(day: 0), completionDays: [start], startDate: start, calendar: calendar
        )
        let first = try XCTUnwrap(requests.map(\.date).min())
        XCTAssertEqual(calendar.dateComponents([.month, .day], from: first), DateComponents(month: 3, day: 31))
    }

    func testMonthDayDoneTodayBeforeReminderSkipsToday() throws {
        let calendar = try berlin()
        let start = try date(calendar, 2027, 1, 15, 7)
        let requests = HabitNotificationService.requests(
            for: monthHabit(day: 15), completionDays: [start], startDate: start, calendar: calendar
        )
        let first = try XCTUnwrap(requests.map(\.date).min())
        XCTAssertEqual(calendar.dateComponents([.month, .day, .hour], from: first), DateComponents(month: 2, day: 15, hour: 9))
    }

    func testMonthDayWithoutReminderPlansNothing() throws {
        let habit = monthHabit(day: 0)
        habit.timePreset = .noReminder
        XCTAssertTrue(HabitNotificationService.requests(for: habit, completionDays: [], startDate: .now, calendar: .current).isEmpty)
    }

    // MARK: - Mehrmals pro Woche bleibt wie bisher

    func testWeeklyGoalResetsAtWeekChange() throws {
        let calendar = try berlin()
        let habit = Habit(name: "Laufen", recurrence: .weekly, anchorDate: .distantPast)
        habit.targetCount = 2
        let sundayDate = try date(calendar, 2027, 1, 10)
        let done = [try date(calendar, 2027, 1, 5), try date(calendar, 2027, 1, 7)]
        XCTAssertFalse(habit.isDue(on: sundayDate, calendar: calendar, completionDays: done))
        XCTAssertTrue(habit.isDue(on: try date(calendar, 2027, 1, 11), calendar: calendar, completionDays: done))
        XCTAssertEqual(HabitProgress.period(for: habit, on: sundayDate, completionDays: done, calendar: calendar)?.done, 2)
    }

    // MARK: - Uhr

    private func watchContext() throws -> ModelContext {
        let schema = Schema([Habit.self, HabitCompletion.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return ModelContext(container)
    }

    func testWatchGetsTimeOfTodaysWeekday() throws {
        let calendar = try berlin()
        let context = try watchContext()
        let work = workHabit()
        let month = monthHabit(day: 0)
        let weekly = Habit(name: "Laufen", recurrence: .weekly, anchorDate: .distantPast)
        [work, month, weekly].forEach(context.insert)
        try context.save()

        let friday = try date(calendar, 2027, 1, 8, 9)
        let fridayState = WatchHabitIntake.todayState(in: context, now: friday, calendar: calendar)
        XCTAssertEqual(fridayState.items.map(\.name), ["Stunden schreiben"])
        XCTAssertEqual(fridayState.items.first?.time, Habit.timeText(minutes: 13 * 60))

        let monday = try date(calendar, 2027, 1, 4, 9)
        XCTAssertEqual(WatchHabitIntake.todayState(in: context, now: monday, calendar: calendar).items.first?.time,
                       Habit.timeText(minutes: 15 * 60))

        // Freitag, 31. Dezember 2027: Monatsende (9 Uhr) vor Stunden schreiben (13 Uhr).
        let newYearsEve = try date(calendar, 2027, 12, 31, 8)
        let state = WatchHabitIntake.todayState(in: context, now: newYearsEve, calendar: calendar)
        XCTAssertEqual(state.items.map(\.name), ["Miete prüfen", "Stunden schreiben"])
        XCTAssertEqual(state.items.map(\.time), [Habit.timeText(minutes: 9 * 60), Habit.timeText(minutes: 13 * 60)])
    }

    func testWatchMessageWithoutTimeStillDecodes() throws {
        // Ein älterer Stand ohne `time` muss weiter lesbar sein, und umgekehrt.
        let json = #"{"day":"2027-01-08T00:00:00Z","items":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Lesen","isDone":false}]}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let state = try decoder.decode(WatchHabitState.self, from: Data(json.utf8))
        XCTAssertNil(state.items.first?.time)

        let context = try WatchHabitMessage.context(for: WatchHabitState(day: .now, items: [
            WatchHabitItem(id: UUID(), name: "Lesen", isDone: true, time: "13:00"),
        ]))
        XCTAssertEqual(WatchHabitMessage.state(from: context)?.items.first?.time, "13:00")
    }
}
