@testable import Elyra_Vita
import Foundation
import SwiftData
import XCTest

/// Abschlüsse nach einem Wechsel der Zeitzone (#45): Ein Abschluss bleibt auf
/// dem Kalendertag, an dem er gespeichert wurde, egal wo man später nachsieht.
@MainActor
final class HabitTimeZoneTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUpWithError() throws {
        container = try AppModelContainer.make(storeURL: nil, inMemory: true)
        context = ModelContext(container)
    }

    override func tearDownWithError() throws {
        context = nil
        container = nil
    }

    // MARK: - Hilfen

    private func calendar(_ identifier: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: identifier)!
        return calendar
    }

    private var berlin: Calendar { calendar("Europe/Berlin") }
    private var newYork: Calendar { calendar("America/New_York") }
    private var auckland: Calendar { calendar("Pacific/Auckland") }

    private func date(_ day: Int, _ hour: Int = 0, month: Int = 12, in calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    /// Abschluss, wie ihn das Gerät in der Zeitzone von `calendar` gespeichert hat.
    private func completion(_ habit: Habit, day: Int, month: Int = 12, savedIn calendar: Calendar) -> HabitCompletion {
        let completion = HabitCompletion(habitID: habit.id, day: .now)
        completion.day = date(day, month: month, in: calendar)
        context.insert(completion)
        return completion
    }

    private func makeHabit() -> Habit {
        let habit = Habit(name: "Lesen", anchorDate: date(1, in: berlin))
        context.insert(habit)
        return habit
    }

    // MARK: - Kalendertag

    func testBerlinDayStaysInNewYork() {
        let stored = date(18, in: berlin)
        XCTAssertEqual(PlainDay.storedDay(stored, calendar: newYork), date(18, in: newYork))
    }

    func testAucklandDayStaysInBerlin() {
        let stored = date(18, in: auckland)
        XCTAssertEqual(PlainDay.storedDay(stored, calendar: berlin), date(18, in: berlin))
    }

    func testBerlinDayStaysInAuckland() {
        let stored = date(18, in: berlin)
        XCTAssertEqual(PlainDay.storedDay(stored, calendar: auckland), date(18, in: auckland))
    }

    func testSummerDayStaysAcrossZones() {
        let stored = date(18, month: 7, in: newYork)
        XCTAssertEqual(PlainDay.storedDay(stored, calendar: auckland), date(18, month: 7, in: auckland))
        XCTAssertEqual(PlainDay.storedDay(stored, calendar: berlin), date(18, month: 7, in: berlin))
    }

    /// Ohne Reise bleibt alles wie bisher, auch am Rand der Zeitzonen.
    func testSameZoneKeepsDayEverywhere() {
        for identifier in ["Europe/Berlin", "Pacific/Kiritimati", "Pacific/Niue", "Pacific/Auckland", "UTC"] {
            let calendar = calendar(identifier)
            let stored = date(18, in: calendar)
            XCTAssertEqual(PlainDay.storedDay(stored, calendar: calendar), stored, identifier)
        }
    }

    // MARK: - Abhaken

    func testDoneInBerlinStaysDoneTodayInNewYork() {
        let habit = makeHabit()
        let done = completion(habit, day: 18, savedIn: berlin)
        let morning = date(18, 9, in: newYork)

        XCTAssertTrue(done.isOn(morning, calendar: newYork))
        XCTAssertTrue(HabitDayToggle.isDone(habit, on: morning, completions: [done], calendar: newYork))
        XCTAssertTrue(HabitCompletionIndex([done], day: morning, calendar: newYork).isDone(habit.id))
        XCTAssertEqual(
            HabitCompletionIndex([done], day: morning, calendar: newYork).days(for: habit.id),
            [date(18, in: newYork)]
        )
    }

    func testDoneInAucklandIsNotDoneTheDayBeforeInBerlin() {
        let habit = makeHabit()
        let done = completion(habit, day: 18, savedIn: auckland)

        XCTAssertFalse(HabitDayToggle.isDone(habit, on: date(17, 20, in: berlin), completions: [done], calendar: berlin))
        XCTAssertTrue(HabitDayToggle.isDone(habit, on: date(18, 8, in: berlin), completions: [done], calendar: berlin))
    }

    func testCheckingAgainAfterTravelAddsNoSecondCompletion() throws {
        let habit = makeHabit()
        let done = completion(habit, day: 18, savedIn: berlin)

        let changed = HabitCompletionStore.setDone(
            true, habit: habit, day: date(18, 9, in: newYork), completions: [done], in: context, calendar: newYork
        )
        XCTAssertFalse(changed)
        XCTAssertEqual(try context.fetch(FetchDescriptor<HabitCompletion>()).count, 1)
    }

    func testUncheckAfterTravelRemovesTheRightDay() throws {
        let habit = makeHabit()
        let today = completion(habit, day: 18, savedIn: berlin)
        let yesterday = completion(habit, day: 17, savedIn: berlin)

        HabitCompletionStore.setDone(
            false, habit: habit, day: date(18, 9, in: newYork), completions: [today, yesterday],
            in: context, calendar: newYork
        )
        let left = try context.fetch(FetchDescriptor<HabitCompletion>())
        XCTAssertEqual(left.map(\.id), [yesterday.id])
    }

    func testDuplicatesFromTwoZonesAreRemoved() throws {
        let habit = makeHabit()
        _ = completion(habit, day: 18, savedIn: berlin)
        _ = completion(habit, day: 18, savedIn: newYork)
        _ = completion(habit, day: 17, savedIn: newYork)

        try HabitCompletionStore.removeDuplicates(in: context)
        XCTAssertEqual(try context.fetch(FetchDescriptor<HabitCompletion>()).count, 2)
    }

    // MARK: - Heute, Erinnerungen, Health

    func testAgendaKeepsHabitDoneAfterTravel() {
        let habit = makeHabit()
        habit.recurrenceRawValue = HabitRecurrence.weekly.rawValue
        let done = completion(habit, day: 18, savedIn: berlin)
        let evening = date(18, 20, in: newYork)

        // Wöchentlich und heute erledigt: bleibt in der Liste stehen.
        let due = TodayAgenda.dueHabits([habit], completions: [done], on: evening, calendar: newYork)
        XCTAssertEqual(due.map(\.id), [habit.id])
    }

    func testDeliveredReminderOfDoneDayIsRemovedAfterTravel() {
        let habit = makeHabit()
        let done = completion(habit, day: 18, savedIn: berlin)
        let reminder = HabitNotificationService.DeliveredReminder(
            identifier: "a", habitID: habit.id.uuidString, date: date(18, 19, in: newYork)
        )
        XCTAssertEqual(
            HabitNotificationService.deliveredToRemove([reminder], completions: [done], calendar: newYork),
            ["a"]
        )
    }

    func testAutoCheckDayStaysAfterTravel() {
        let habit = makeHabit()
        habit.autoMetricRaw = HabitAutoMetric.steps.rawValue
        habit.autoTarget = 8000
        habit.autoCheckedDay = date(18, in: berlin)
        habit.autoPausedDay = date(18, in: berlin)

        XCTAssertTrue(habit.isAutoChecked(on: date(18, 20, in: newYork), calendar: newYork))
        XCTAssertTrue(habit.isAutoPaused(on: date(18, 20, in: newYork), calendar: newYork))
        XCTAssertFalse(habit.isAutoPaused(on: date(17, 20, in: newYork), calendar: newYork))
    }
}
