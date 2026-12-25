@testable import Elyra_Vita
import Foundation
import SwiftData
import UserNotifications
import XCTest

/// Gewohnheiten pausieren: Text der Pausen, Serien je Wiederholung, Fälligkeit,
/// Wochen- und Monatsziele, Erinnerungen, Uhr und Automatik.
@MainActor
final class HabitPauseTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        calendar.locale = Locale(identifier: "de_DE")
        calendar.firstWeekday = 2
        return calendar
    }

    /// Tag im Dezember 2026 (der 1. ist ein Dienstag), sonst im angegebenen Monat.
    private func day(_ day: Int, month: Int = 12, year: Int = 2026, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)) ?? .distantPast
    }

    private func days(_ range: ClosedRange<Int>, month: Int = 12, year: Int = 2026) -> [Date] {
        range.map { day($0, month: month, year: year) }
    }

    private func pause(_ start: Date, _ end: Date?) -> HabitPause {
        HabitPause(start: start, end: end)
    }

    private func habit(_ recurrence: HabitRecurrence = .daily, pauses: [HabitPause] = []) -> Habit {
        let habit = Habit(name: "Stunden schreiben", recurrence: recurrence, anchorDate: .distantPast)
        habit.pausesRaw = Habit.encodePauses(pauses, calendar: calendar)
        return habit
    }

    // MARK: - Gestern noch offen

    func testOpenHabitsSkipsDoneWeeklyAndNewOnes() {
        let open = habit()
        let done = habit()
        let weekly = habit(.weekly)
        let new = Habit(name: "Neu", recurrence: .daily, anchorDate: day(25))
        let completions = [HabitCompletion(habitID: done.id, day: day(24), calendar: calendar)]
        let all = [open, done, weekly, new]

        let result = TodayAgenda.openHabits(all, completions: completions, on: day(24), calendar: calendar)
        XCTAssertEqual(result.map(\.id), [open.id])

        let kept = TodayAgenda.openHabits(
            all, completions: completions, on: day(24), keeping: [done.id], calendar: calendar
        )
        XCTAssertEqual(Set(kept.map(\.id)), [open.id, done.id])
    }

    // MARK: - Text

    func testPausesRoundTripSortedAndMerged() {
        let raw = Habit.encodePauses([
            pause(day(1, month: 3, year: 2027), nil),
            pause(day(20), day(16, month: 1, year: 2027)),
        ], calendar: calendar)
        XCTAssertEqual(raw, "2026-12-20/2027-01-16;2027-03-01/")
        XCTAssertEqual(Habit.parsePauses(raw, calendar: calendar), [
            pause(day(20), day(16, month: 1, year: 2027)),
            pause(day(1, month: 3, year: 2027), nil),
        ])
        XCTAssertEqual(Habit.encodePauses([], calendar: calendar), "")
        XCTAssertEqual(Habit.parsePauses("", calendar: calendar), [])
    }

    func testInvalidEntriesAreSkippedAndNeighboursMerged() {
        let parsed = Habit.parsePauses(
            "x;2026-02-31/;2026-12-10/2026-12-01;2026-12-01/2026-12-03; 2026-12-04/2026-12-05 ;2026-13-01/;/2026-12-09",
            calendar: calendar
        )
        // Angrenzend (3. und 4.) wird ein Zeitraum; Ende vor Beginn und unmögliche Tage fallen weg.
        XCTAssertEqual(parsed, [pause(day(1), day(5))])
        // Ein offener Zeitraum schluckt alle späteren.
        XCTAssertEqual(
            Habit.encodePauses(Habit.parsePauses("2026-12-01/;2026-12-20/2026-12-24", calendar: calendar), calendar: calendar),
            "2026-12-01/"
        )
    }

    func testIsPausedIncludesStartAndEndDay() {
        let habit = habit(pauses: [pause(day(10), day(12))])
        XCTAssertFalse(habit.isPaused(on: day(9, hour: 23), calendar: calendar))
        XCTAssertTrue(habit.isPaused(on: day(10, hour: 0), calendar: calendar))
        XCTAssertTrue(habit.isPaused(on: day(12, hour: 23), calendar: calendar))
        XCTAssertFalse(habit.isPaused(on: day(13), calendar: calendar))
        XCTAssertEqual(habit.pauseText(on: day(11), calendar: calendar)?.hasPrefix("Pausiert bis 12."), true)
        XCTAssertNil(habit.pauseText(on: day(13), calendar: calendar))
        XCTAssertEqual(self.habit(pauses: [pause(day(10), nil)]).pauseText(on: day(30), calendar: calendar), "Pausiert")
    }

    // MARK: - Serie täglich

    func testDailyStreakSurvivesPauseInTheMiddle() {
        let completions = days(1 ... 10) + days(21 ... 22)
        let paused = habit(pauses: [pause(day(11), day(20))])
        XCTAssertEqual(paused.currentStreak(on: day(23, hour: 9), calendar: calendar, completionDays: completions), 12)
        // Ohne Pause bricht die Lücke die Serie.
        XCTAssertEqual(habit().currentStreak(on: day(23, hour: 9), calendar: calendar, completionDays: completions), 2)
    }

    func testDailyStreakWithPauseAtTheStart() {
        let paused = habit(pauses: [pause(day(1), day(5))])
        XCTAssertEqual(paused.currentStreak(on: day(10), calendar: calendar, completionDays: days(6 ... 10)), 5)
        // Am ersten Tag nach der Pause ist noch nichts erledigt: keine Serie, kein Fehler.
        XCTAssertEqual(paused.currentStreak(on: day(6), calendar: calendar, completionDays: []), 0)
    }

    func testDailyStreakWithOpenEndedPause() {
        let paused = habit(pauses: [pause(day(11), nil)])
        XCTAssertEqual(paused.currentStreak(on: day(20), calendar: calendar, completionDays: days(1 ... 10)), 10)
        // An einem Pausentag abgehakt zählt mit.
        XCTAssertEqual(paused.currentStreak(on: day(20), calendar: calendar, completionDays: days(1 ... 10) + [day(15)]), 11)
        XCTAssertEqual(paused.currentStreak(on: day(20), calendar: calendar, completionDays: days(1 ... 10) + [day(20)]), 11)
    }

    func testDailyStreakWithTwoPauses() {
        let paused = habit(pauses: [pause(day(4), day(6)), pause(day(10), day(12))])
        let completions = days(1 ... 3) + days(7 ... 9) + [day(13)]
        XCTAssertEqual(paused.currentStreak(on: day(14), calendar: calendar, completionDays: completions), 7)
        // Ein verpasster Tag nach der Pause bricht wie sonst.
        XCTAssertEqual(paused.currentStreak(on: day(15), calendar: calendar, completionDays: completions), 0)
    }

    // MARK: - Serie feste Tage

    func testSelectedDaysStreakSkipsPausedScheduledDays() {
        let paused = habit(.selectedDays, pauses: [pause(day(8), day(13))])
        // Montag, Mittwoch, Freitag (1 = Sonntag).
        paused.selectedWeekdaysMask = (1 << 1) | (1 << 3) | (1 << 5)
        let completions = [day(2), day(4), day(7), day(14)]
        XCTAssertEqual(paused.currentStreak(on: day(14), calendar: calendar, completionDays: completions), 4)
        paused.pausesRaw = ""
        XCTAssertEqual(paused.currentStreak(on: day(14), calendar: calendar, completionDays: completions), 1)
    }

    func testMonthDayStreakSkipsPausedDate() {
        let paused = habit(.monthDay, pauses: [pause(day(10), day(20))])
        paused.monthDay = 15
        let completions = [day(15, month: 9), day(15, month: 10), day(15, month: 11)]
        XCTAssertEqual(paused.currentStreak(on: day(23), calendar: calendar, completionDays: completions), 3)
        paused.pausesRaw = ""
        XCTAssertEqual(paused.currentStreak(on: day(23), calendar: calendar, completionDays: completions), 0)
    }

    // MARK: - Wochen- und Monatsziele

    func testWeeklyTargetShrinksAndFullyPausedWeekIsSkipped() {
        // Woche 7.–13.12.: vier Tage pausiert; Woche 14.–20.12. ganz pausiert.
        let weekly = habit(.weekly, pauses: [pause(day(7), day(10)), pause(day(14), day(20))])
        weekly.targetCount = 3
        XCTAssertEqual(weekly.periodTarget(on: day(2), calendar: calendar), 3)
        XCTAssertEqual(weekly.periodTarget(on: day(11), calendar: calendar), 2)
        XCTAssertNil(weekly.periodTarget(on: day(16), calendar: calendar))

        let completions = [day(1), day(2), day(3), day(11), day(12)]
        XCTAssertEqual(weekly.currentStreak(on: day(23), calendar: calendar, completionDays: completions), 2)
        // Ohne Pause reicht die zweite Woche nicht, die dritte ist leer.
        weekly.pausesRaw = ""
        XCTAssertEqual(weekly.currentStreak(on: day(23), calendar: calendar, completionDays: completions), 0)
    }

    func testPartialTargetRoundsUpToAtLeastOne() {
        let weekly = habit(.weekly, pauses: [pause(day(7), day(12))])
        weekly.targetCount = 3
        // Ein freier Tag: 3 × 1/7 aufgerundet = 1.
        XCTAssertEqual(weekly.periodTarget(on: day(13), calendar: calendar), 1)
        weekly.targetCount = 7
        XCTAssertEqual(weekly.periodTarget(on: day(13), calendar: calendar), 1)
        let progress = HabitProgress.period(for: weekly, on: day(13), completionDays: [], calendar: calendar)
        XCTAssertEqual(progress?.target, 1)
    }

    func testMonthlyTargetPartlyAndFullyPaused() {
        let monthly = habit(.monthly, pauses: [pause(day(1), day(16))])
        monthly.targetCount = 4
        // 15 von 31 Tagen frei: 4 × 15/31 = 1,9 → 2.
        XCTAssertEqual(monthly.periodTarget(on: day(20), calendar: calendar), 2)
        let completions = days(1 ... 4, month: 11) + [day(18), day(19)]
        XCTAssertEqual(monthly.currentStreak(on: day(5, month: 1, year: 2027), calendar: calendar, completionDays: completions), 2)

        let skipped = habit(.monthly, pauses: [pause(day(1, month: 11), day(30, month: 11))])
        skipped.targetCount = 2
        let other = [day(3, month: 10), day(4, month: 10), day(3), day(4)]
        XCTAssertEqual(skipped.currentStreak(on: day(31), calendar: calendar, completionDays: other), 2)
    }

    // MARK: - Fälligkeit

    func testNothingIsDueOnPausedDays() {
        let daily = habit(pauses: [pause(day(10), day(12))])
        XCTAssertTrue(daily.isDue(on: day(9), calendar: calendar))
        XCTAssertFalse(daily.isDue(on: day(10), calendar: calendar))
        XCTAssertFalse(daily.isDue(on: day(12, hour: 20), calendar: calendar))
        XCTAssertTrue(daily.isDue(on: day(13), calendar: calendar))

        let weekly = habit(.weekly, pauses: [pause(day(7), day(10))])
        weekly.targetCount = 3
        XCTAssertFalse(weekly.isDue(on: day(8), calendar: calendar))
        XCTAssertTrue(weekly.isDue(on: day(11), calendar: calendar, completionDays: [day(11)]))
        // Anteiliges Ziel 2 erreicht: nicht mehr fällig.
        XCTAssertFalse(weekly.isDue(on: day(12), calendar: calendar, completionDays: [day(11), day(12)]))

        let open = habit(.selectedDays, pauses: [pause(day(1), nil)])
        open.selectedWeekdaysMask = 0b1111111
        XCTAssertFalse(open.isDue(on: day(1, month: 6, year: 2027), calendar: calendar))
    }

    func testTodayShowsPausedHabitOnlyWhenCheckedAnyway() {
        let paused = habit(pauses: [pause(day(10), nil)])
        let active = Habit(name: "Lesen", anchorDate: .distantPast)
        let today = day(14, hour: 12)
        XCTAssertEqual(
            TodayAgenda.progressHabits([paused, active], completions: [], on: today, calendar: calendar).map(\.name),
            ["Lesen"]
        )
        let done = HabitCompletion(habitID: paused.id, day: today)
        XCTAssertEqual(
            Set(TodayAgenda.dueHabits([paused, active], completions: [done], on: today, calendar: calendar).map(\.name)),
            ["Lesen", "Stunden schreiben"]
        )
    }

    func testWatchStateLeavesOutPausedHabits() throws {
        let container = try TestStore.inMemory()
        let context = ModelContext(container)
        let now = Date.now
        let paused = Habit(name: "Pausiert", anchorDate: .distantPast)
        paused.addPause(HabitPause(start: Calendar.current.startOfDay(for: now), end: nil))
        context.insert(paused)
        context.insert(Habit(name: "Aktiv", anchorDate: .distantPast))
        try context.save()
        XCTAssertEqual(WatchHabitIntake.todayState(in: context, now: now).items.map(\.name), ["Aktiv"])
    }

    func testHealthAutomationDoesNotCheckPausedDays() {
        let walk = habit(pauses: [pause(day(10), day(12))])
        walk.autoMetricRaw = HabitAutoMetric.steps.rawValue
        walk.autoTarget = 8000
        XCTAssertFalse(HabitAutoCheck.shouldCheck(walk, value: 12000, completionDays: [], now: day(11, hour: 14), calendar: calendar))
        XCTAssertTrue(HabitAutoCheck.shouldCheck(walk, value: 12000, completionDays: [], now: day(13, hour: 14), calendar: calendar))
    }

    // MARK: - Ändern

    func testEndPauseKeepsPastDaysAndFuturePauses() {
        let habit = habit(pauses: [pause(day(10), nil), ])
        habit.endPause(today: day(14, hour: 9), calendar: calendar)
        XCTAssertEqual(habit.pauses(calendar: calendar), [pause(day(10), day(13))])
        XCTAssertTrue(habit.isDue(on: day(14), calendar: calendar))

        // Am selben Tag begonnen: Die Pause fällt ganz weg; eine spätere bleibt.
        let sameDay = self.habit(pauses: [pause(day(14), day(16)), pause(day(25), day(27))])
        sameDay.endPause(today: day(14), calendar: calendar)
        XCTAssertEqual(sameDay.pauses(calendar: calendar), [pause(day(25), day(27))])
        // Ohne laufende Pause ändert sich nichts.
        sameDay.endPause(today: day(20), calendar: calendar)
        XCTAssertEqual(sameDay.pauses(calendar: calendar), [pause(day(25), day(27))])
    }

    func testSetPauseReplacesOnlyCurrentOrUpcoming() {
        let habit = habit(pauses: [pause(day(1), day(3)), pause(day(20), day(24))])
        XCTAssertEqual(habit.currentOrUpcomingPause(from: day(10), calendar: calendar), pause(day(20), day(24)))
        habit.setPause(pause(day(18), nil), today: day(10), calendar: calendar)
        XCTAssertEqual(habit.pauses(calendar: calendar), [pause(day(1), day(3)), pause(day(18), nil)])
        // Geplante Pause zurücknehmen: Sie fällt weg, die vergangene bleibt.
        habit.setPause(nil, today: day(10), calendar: calendar)
        XCTAssertEqual(habit.pauses(calendar: calendar), [pause(day(1), day(3))])
        XCTAssertFalse(habit.hasPause(from: day(10), calendar: calendar))
    }

    func testAddPauseMergesForPauseAll() {
        let habit = habit(pauses: [pause(day(20), day(24))])
        habit.addPause(pause(day(22), day(31)), calendar: calendar)
        XCTAssertEqual(habit.pausesRaw, "2026-12-20/2026-12-31")
        let before = habit.updatedAt
        habit.addPause(pause(day(21), day(23)), calendar: calendar)
        XCTAssertEqual(habit.updatedAt, before, "Ohne Änderung bleibt der Zeitstempel")
    }

    func testEarliestPauseStartIsFourteenDaysBack() {
        XCTAssertEqual(Habit.earliestPauseStart(today: day(15, hour: 18), calendar: calendar), day(1))
    }

    // MARK: - Erinnerungen

    func testDailyRemindersSkipPausedDays() {
        let daily = habit(pauses: [pause(day(11), day(13))])
        daily.timePreset = .custom
        daily.reminderHour = 9
        let requests = HabitNotificationService.requests(
            for: daily, completionDays: [], startDate: day(10, hour: 7), calendar: calendar
        )
        let fireDays = requests.map { calendar.startOfDay(for: $0.date) }
        XCTAssertEqual(requests.count, 14)
        XCTAssertEqual(fireDays.first, day(10))
        XCTAssertFalse(fireDays.contains(day(11)))
        XCTAssertFalse(fireDays.contains(day(13)))
        XCTAssertTrue(fireDays.contains(day(14)))
        XCTAssertTrue(requests.allSatisfy { ($0.request.trigger as? UNCalendarNotificationTrigger)?.repeats == false })

        // Eine vergangene Pause ändert nichts: wieder die wiederkehrende Erinnerung.
        let repeating = HabitNotificationService.requests(
            for: daily, completionDays: [], startDate: day(20, hour: 7), calendar: calendar
        )
        XCTAssertEqual(repeating.count, 1)
        XCTAssertEqual((repeating.first?.request.trigger as? UNCalendarNotificationTrigger)?.repeats, true)
    }

    func testOpenPauseHasNoRemindersAndLongPausePlansAfterIt() {
        let open = habit(pauses: [pause(day(10), nil)])
        open.timePreset = .morning
        XCTAssertTrue(HabitNotificationService.requests(
            for: open, completionDays: [], startDate: day(12), calendar: calendar
        ).isEmpty)

        let holiday = habit(.selectedDays, pauses: [pause(day(10), day(7, month: 1, year: 2027))])
        holiday.selectedWeekdaysMask = 1 << 1 // Montag
        holiday.timePreset = .morning
        let requests = HabitNotificationService.requests(
            for: holiday, completionDays: [], startDate: day(12), calendar: calendar
        )
        XCTAssertEqual(requests.first.map { calendar.startOfDay(for: $0.date) }, day(11, month: 1, year: 2027))
    }

    func testWeeklyRemindersAvoidPausedDays() {
        let weekly = habit(.weekly, pauses: [pause(day(14), day(17))])
        weekly.targetCount = 3
        let start = day(14, hour: 6)
        let planned = (0 ..< 7).compactMap { offset -> Date? in
            guard let candidate = calendar.date(byAdding: .day, value: offset, to: day(14)) else { return nil }
            return HabitNotificationService.shouldSchedule(
                habit: weekly, on: candidate, from: start, calendar: calendar, completionDays: []
            ) ? candidate : nil
        }
        // Drei freie Tage (18.–20.), anteiliges Ziel 2.
        XCTAssertEqual(planned.count, 2)
        XCTAssertTrue(planned.allSatisfy { $0 >= day(18) })
    }
}
