@testable import Elyra_Vita
import Foundation
import XCTest

/// Rechnungen hinter der neuen Optik von Listen und Verlauf.
@MainActor
final class PlanningAnalysisLookTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "de_DE")
        calendar.firstWeekday = 2
        return calendar
    }()

    /// 2026-12-11 ist ein Freitag.
    private func date(_ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    // MARK: - Fälligkeit

    func testDueLabelNamesTodayTomorrowAndOverdue() {
        let now = date(11, hour: 9)
        XCTAssertEqual(TodoDue.label(for: date(11, hour: 18), now: now, calendar: calendar).text, "Heute")
        XCTAssertEqual(TodoDue.label(for: date(11), now: now, calendar: calendar).urgency, .today)
        XCTAssertEqual(TodoDue.label(for: date(12), now: now, calendar: calendar).text, "Morgen")
        XCTAssertEqual(TodoDue.label(for: date(10), now: now, calendar: calendar).text, "Gestern")
        XCTAssertEqual(TodoDue.label(for: date(10), now: now, calendar: calendar).urgency, .overdue)
        XCTAssertEqual(TodoDue.label(for: date(3), now: now, calendar: calendar).urgency, .overdue)
        XCTAssertTrue(TodoDue.label(for: date(3), now: now, calendar: calendar).text.hasPrefix("3."))
    }

    func testDueLabelUsesWeekdayWithinAWeekAndDateLater() {
        let now = date(11, hour: 9)
        // 15.12.2026 ist ein Dienstag.
        let tuesday = TodoDue.label(for: date(15), now: now, calendar: calendar)
        XCTAssertEqual(tuesday.text, "Di")
        XCTAssertEqual(tuesday.urgency, .upcoming)
        let later = TodoDue.label(for: date(24), now: now, calendar: calendar)
        XCTAssertTrue(later.text.hasPrefix("24."), later.text)
        XCTAssertTrue(later.accessibilityText.contains("Dezember"), later.accessibilityText)
    }

    // MARK: - Erledigte Aufgaben

    func testCompletedSplitsTodayFromEarlierNewestFirst() {
        let list = TodoList(name: "Privat")
        let tasks = (0 ..< 8).map { index in
            let task = TodoTask(listID: list.id, title: "Aufgabe \(index)", sortOrder: index)
            if index > 0 {
                task.isCompleted = true
                task.completedAt = date(1 + index)
            }
            return task
        }
        let content = TodoListContent(list: list, tasks: tasks, completions: [], today: "2026-12-08")
        XCTAssertEqual(content.completedToday.map(\.title), ["Aufgabe 7"])
        XCTAssertEqual(content.completedEarlier.first?.title, "Aufgabe 6")
        XCTAssertEqual(content.completedEarlier.count, 6)
        XCTAssertFalse(content.completedEarlier.contains { !$0.isCompleted })
    }

    // MARK: - Gewohnheiten

    func testWeeklyPeriodCountsUniqueDaysOfTheCurrentWeek() {
        let habit = Habit(name: "Sport", recurrence: .weekly, anchorDate: date(1))
        habit.targetCount = 3
        // Woche Mo 7.12. bis So 13.12.; der 6.12. gehört zur Vorwoche.
        let days = [date(6), date(7, hour: 8), date(7, hour: 20), date(9)]
        let period = HabitProgress.period(for: habit, on: date(11), completionDays: days, calendar: calendar)
        XCTAssertEqual(period, HabitProgress.Period(done: 2, target: 3, unit: "Woche"))
        XCTAssertEqual(period?.text, "2 von 3 diese Woche")
    }

    func testMonthlyPeriodAndDailyHasNone() {
        let monthly = Habit(name: "Fotos", recurrence: .monthly, anchorDate: date(1))
        monthly.targetCount = 2
        let period = HabitProgress.period(for: monthly, on: date(11), completionDays: [date(2), date(5), date(9)], calendar: calendar)
        XCTAssertEqual(period?.text, "2 von 2 diesen Monat")
        let daily = Habit(name: "Lesen", recurrence: .daily, anchorDate: date(1))
        XCTAssertNil(HabitProgress.period(for: daily, on: date(11), completionDays: [], calendar: calendar))
    }

    func testDayProgressTexts() {
        XCTAssertEqual(HabitProgress.Day(done: 2, total: 9, longestStreak: 31).title, "Noch 7 offen")
        XCTAssertEqual(HabitProgress.Day(done: 3, total: 3, longestStreak: 0).title, "Alles geschafft")
        XCTAssertEqual(HabitProgress.Day(done: 0, total: 0, longestStreak: 0).title, "Heute nichts fällig")
        XCTAssertEqual(HabitProgress.Day(done: 0, total: 0, longestStreak: 0).fraction, 0)
        XCTAssertEqual(HabitProgress.Day(done: 1, total: 4, longestStreak: 12).subtitle, "Längste Serie: 12 in Folge")
    }

    func testSymbolFollowsReminderTime() {
        XCTAssertEqual(HabitProgress.symbol(reminderHour: 7), "sunrise.fill")
        XCTAssertEqual(HabitProgress.symbol(reminderHour: 12), "sun.max.fill")
        XCTAssertEqual(HabitProgress.symbol(reminderHour: 21), "moon.stars.fill")
        XCTAssertEqual(HabitProgress.symbol(reminderHour: nil), "leaf.fill")
    }

    // MARK: - Wochenrückblick

    func testWeeklyReviewIsNilWithoutEntriesInTheLastSevenDays() {
        let review = AnalysisWeeklyReview.make(
            water: [(date(1), 2000)], calories: [], weight: [], habitCompletions: [],
            waterGoal: 2000, calorieGoal: 1800, now: date(11), calendar: calendar
        )
        XCTAssertNil(review)
    }

    func testWeeklyReviewCountsGoalDaysAndAveragesLoggedDays() throws {
        let review = try XCTUnwrap(AnalysisWeeklyReview.make(
            water: [(date(9), 1500), (date(9, hour: 18), 1000), (date(10), 2500), (date(11), 300)],
            calories: [(date(10), 2000), (date(11), 1000)],
            weight: [(date(5, hour: 7), 81.0), (date(11, hour: 7), 80.1)],
            habitCompletions: [date(10), date(11), date(11)],
            waterGoal: 2500,
            calorieGoal: 1800,
            now: date(11, hour: 20),
            calendar: calendar
        ))
        XCTAssertEqual(review.lines.map(\.kind), [.water, .calories, .weight, .habits])
        // Wasser erst ab dem 9.: gezählt werden die Tage 9 bis 11.
        XCTAssertEqual(review.lines[0].text, "Wasserziel an 2 von 3 Tagen erreicht")
        XCTAssertEqual(review.lines[1].text, "Im Schnitt 1.500 kcal an 2 Tagen mit Einträgen (Ziel 1.800 kcal)")
        XCTAssertEqual(review.lines[2].text, "−0,9 kg seit der ersten Messung der Woche")
        XCTAssertEqual(review.lines[3].text, "3-mal Gewohnheiten erledigt, an 2 von 7 Tagen")
    }

    func testWeeklyReviewCountsAllSevenDaysWithEarlierWater() throws {
        let review = try XCTUnwrap(AnalysisWeeklyReview.make(
            water: [(date(1), 2500), (date(10), 2500)], calories: [], weight: [], habitCompletions: [],
            waterGoal: 2500, calorieGoal: 1800, now: date(11), calendar: calendar
        ))
        XCTAssertEqual(review.lines.first?.text, "Wasserziel an 1 von 7 Tagen erreicht")
    }

    func testWeeklyReviewLeavesOutMissingMetrics() throws {
        let review = try XCTUnwrap(AnalysisWeeklyReview.make(
            water: [], calories: [], weight: [(date(10), 80)], habitCompletions: [],
            waterGoal: 2500, calorieGoal: 1800, now: date(11), calendar: calendar
        ))
        XCTAssertEqual(review.lines.count, 1)
        XCTAssertEqual(review.lines.first?.text, "Eine Messung: 80,0 kg")
    }

    func testRangeSubtitles() {
        XCTAssertEqual(AnalysisRange.week.subtitle, "Letzte 7 Tage")
        XCTAssertEqual(AnalysisRange.all.subtitle, "Gesamter Verlauf")
    }
}
