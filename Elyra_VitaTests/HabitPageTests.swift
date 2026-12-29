@testable import Elyra_Vita
import SwiftData
import XCTest

/// Gruppen, Woche und Texte der Seite Gewohnheiten.
@MainActor
final class HabitPageTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "de_DE")
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        calendar.firstWeekday = 2
        return calendar
    }()

    /// Tag im Dezember 2026; der 11. ist ein Freitag.
    private func day(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day)) ?? .distantPast
    }

    private func habit(_ name: String = "Lesen", _ recurrence: HabitRecurrence = .daily, start: Int = 1) -> Habit {
        let habit = Habit(name: name, recurrence: recurrence, anchorDate: day(start))
        habit.timePreset = .noReminder
        return habit
    }

    private func index(_ done: [(Habit, [Int])], today: Int = 11) -> HabitCompletionIndex {
        HabitCompletionIndex(
            done.flatMap { habit, days in days.map { HabitCompletion(habitID: habit.id, day: day($0), calendar: calendar) } },
            day: day(today), calendar: calendar
        )
    }

    private func status(_ habit: Habit, _ days: [Int], missedYesterday: Bool = false) -> HabitStatus {
        HabitStatus(habit: habit, days: days.map(day), missedYesterday: missedYesterday, today: day(11), calendar: calendar)
    }

    // MARK: - Gruppen

    func testEveryHabitStandsInExactlyOneGroup() {
        let open = habit("Offen"), done = habit("Fertig")
        let week = habit("Woche", .weekly), month = habit("Monat", .monthly)
        let resting = habit("Montags", .selectedDays)
        resting.selectedWeekdaysMask = 1 << 1
        let paused = habit("Pause"), pausedDone = habit("Pause, doch gemacht")
        for item in [paused, pausedDone] {
            item.pausesRaw = Habit.encodePauses([HabitPause(start: day(10), end: nil)], calendar: calendar)
        }
        let all = [open, done, week, month, resting, paused, pausedDone]
        let index = index([(done, [11]), (pausedDone, [11]), (week, [11])])
        let groups = HabitDayGroups(all, index: index, today: day(11), calendar: calendar)
        XCTAssertEqual(groups.open.map(\.name), ["Offen"])
        XCTAssertEqual(groups.done.map(\.name), ["Fertig", "Pause, doch gemacht"])
        XCTAssertEqual(groups.week.map(\.name), ["Woche"])
        XCTAssertEqual(groups.month.map(\.name), ["Monat"])
        XCTAssertEqual(groups.resting.map(\.name), ["Montags"])
        XCTAssertEqual(groups.paused.map(\.name), ["Pause"])
        // Kopfkarte und Gruppen zählen dasselbe.
        let today = HabitProgress.week(all, index: index, today: day(11), calendar: calendar).last
        XCTAssertEqual(today, .init(date: day(11), done: 2, total: 3))
    }

    // MARK: - Woche

    func testWeekCountsOnlyWhatWasDue() {
        let read = habit("Lesen"), new = habit("Neu", start: 10)
        let week = HabitProgress.week(
            [read, new, habit("Sport", .weekly)], index: index([(read, [5, 6, 10]), (new, [10])]), today: day(11), calendar: calendar
        )
        XCTAssertEqual(week.map(\.date), (5 ... 11).map(day))
        XCTAssertEqual(week.map(\.done), [1, 1, 0, 0, 0, 2, 0])
        XCTAssertEqual(week.map(\.total), [1, 1, 1, 1, 1, 2, 2])
        XCTAssertEqual(week.map(\.allDone), [true, true, false, false, false, true, false])
    }

    func testLongestStreakNamesTheHabit() {
        let read = habit("Lesen"), sport = habit("Sport", .weekly)
        XCTAssertNil(HabitProgress.longestStreakText([read], index: index([]), today: day(11), calendar: calendar))
        XCTAssertEqual(
            HabitProgress.longestStreakText([sport, read], index: index([(read, [9, 10])]), today: day(11), calendar: calendar),
            "Längste Serie: Lesen, 2 Tage"
        )
    }

    // MARK: - Text unter dem Namen

    func testDailyTexts() {
        XCTAssertEqual(status(habit(), []).text, "Heute zum ersten Mal")
        XCTAssertEqual(status(habit(), [10]).text, "1 Tag in Folge")
        XCTAssertEqual(status(habit(), [9, 10, 11]).text, "3 Tage in Folge")
        XCTAssertEqual(status(habit(), [3]).text, "Heute beginnt eine neue Serie")
        XCTAssertEqual(status(habit(), [8, 9], missedYesterday: true).text, "Gestern fehlt, davor 2 Tage")
        XCTAssertEqual(status(habit(), [], missedYesterday: true).text, "Gestern fehlt")
    }

    func testGoalTexts() {
        let sport = habit("Sport", .weekly)
        sport.targetCount = 2
        XCTAssertEqual(status(sport, [8]).text, "1 von 2 Mal geschafft")
        XCTAssertEqual(status(sport, [8, 9]).text, "Wochenziel geschafft · 1\u{00A0}Woche in Folge")
        // Mehr als das Ziel wird genannt, verlängert die Serie aber nicht.
        XCTAssertEqual(status(sport, [8, 9, 11]).text, "3 Mal geschafft, Ziel war 2 · 1\u{00A0}Woche in Folge")
        // Die neue Woche beginnt wieder bei null.
        XCTAssertEqual(status(sport, [1, 2, 3]).text, "0 von 2 Mal geschafft · 1\u{00A0}Woche in Folge")
        let photos = habit("Fotos", .monthly)
        XCTAssertEqual(status(photos, [2, 9]).text, "2 Mal geschafft, Ziel war 1 · 1\u{00A0}Monat in Folge")
    }

    func testReachedGoalCanStillBeChecked() {
        func isResting(_ habit: Habit, _ days: [Int]) -> Bool {
            HabitProgress.isResting(habit, on: day(11), days: days.map(day), calendar: calendar)
        }
        for recurrence in [HabitRecurrence.weekly, .monthly] {
            let goal = habit("Ziel", recurrence)
            XCTAssertFalse(isResting(goal, []))
            XCTAssertFalse(isResting(goal, [9]))
            XCTAssertFalse(isResting(goal, [9, 11]))
            // Fällig ist es nicht mehr: keine Erinnerung, nicht auf Heute.
            XCTAssertFalse(goal.isDue(on: day(11), calendar: calendar, completionDays: [day(9)]))
            XCTAssertTrue(isResting(habit("Später", recurrence, start: 12), []))
        }
        // Freie Tage bleiben frei.
        let monday = habit("Montags", .selectedDays)
        monday.selectedWeekdaysMask = 1 << 1
        XCTAssertTrue(isResting(monday, [7]))
    }

    func testExtraCheckCountsOncePerDayAndCanBeTakenBack() throws {
        let container = try ModelContainer(
            for: Habit.self, HabitCompletion.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let goal = habit("Ziel", .weekly)
        context.insert(goal)
        func set(_ done: Bool, _ date: Int) throws -> Bool {
            try HabitCompletionStore.setDone(
                done, habit: goal, day: day(date), completions: context.fetch(FetchDescriptor<HabitCompletion>()),
                in: context, calendar: calendar, now: day(11)
            )
        }
        XCTAssertTrue(try set(true, 9))
        XCTAssertTrue(try set(true, 11))
        XCTAssertFalse(try set(true, 11))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<HabitCompletion>()), 2)
        XCTAssertTrue(try set(false, 11))
        XCTAssertEqual(try context.fetch(FetchDescriptor<HabitCompletion>()).map { $0.calendarDay(in: calendar) }, [day(9)])
    }

    func testFixedDaysNameTheirPlan() {
        let gym = habit("Turnen", .selectedDays)
        gym.selectedWeekdaysMask = 1 << 5 // Freitag
        XCTAssertEqual(status(gym, [4]).text, "Zuletzt geschafft · Fr")
        gym.selectedWeekdaysMask = 1 << 1 // Montag
        XCTAssertEqual(status(gym, []).text, "Mo")
        let rent = habit("Miete", .monthDay)
        rent.monthDay = 15
        XCTAssertEqual(status(rent, []).text, "Am 15.")
    }

    func testPauseTextKeepsTheStreak() {
        let read = habit()
        read.pausesRaw = Habit.encodePauses([HabitPause(start: day(10), end: nil)], calendar: calendar)
        XCTAssertEqual(status(read, [8, 9]).text, "Pausiert · Serie\u{00A0}2\u{00A0}Tage")
        XCTAssertNil(status(read, [8, 9]).time)
    }

    func testReminderTimeOnlyWhileOpen() {
        let read = habit()
        read.timePreset = .evening
        XCTAssertEqual(status(read, []).time, Habit.timeText(minutes: 20 * 60))
        XCTAssertNil(status(read, [11]).time)
    }

    // MARK: - Ordnen und Löschen

    func testDraggingInAGroupKeepsTheOthersInPlace() {
        let all = ["A", "x", "B", "y", "C"].map { habit($0) }
        let group = [all[0], all[2], all[4]]
        let result = HabitEditing.reordered(all, group: group, from: IndexSet(integer: 2), to: 0)
        XCTAssertEqual(result.map(\.name), ["C", "x", "A", "y", "B"])
    }

    func testDeletingRemovesOnlyItsCompletions() throws {
        let context = ModelContext(try AppModelContainer.make(storeURL: nil, inMemory: true))
        let read = habit("Lesen"), walk = habit("Gehen")
        [read, walk].forEach(context.insert)
        for habit in [read, walk] { context.insert(HabitCompletion(habitID: habit.id, day: day(10))) }
        try context.save()
        let kept = walk.id
        try HabitEditing.delete(read, in: context)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Habit>()).map(\.name), ["Gehen"])
        XCTAssertEqual(try context.fetch(FetchDescriptor<HabitCompletion>()).map(\.habitID), [kept])
    }
}
