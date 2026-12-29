import SwiftData
import XCTest
@testable import Elyra_Vita

/// Keine Buchungen in der Zukunft (Wasser, Gewicht, Essen, Gewohnheiten).
@MainActor
final class BookingLimitTests: XCTestCase {
    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    private var berlin: Calendar { calendar("Europe/Berlin") }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, in calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    func testTodayAndEarlierAreAllowedTomorrowIsNot() {
        let now = date(18, 13, in: berlin)
        XCTAssertTrue(BookingLimit.allows(day: date(18, 23, in: berlin), now: now, calendar: berlin))
        XCTAssertTrue(BookingLimit.allows(day: date(17, 9, in: berlin), now: now, calendar: berlin))
        XCTAssertFalse(BookingLimit.allows(day: date(19, 0, in: berlin), now: now, calendar: berlin))
    }

    func testFutureDayFallsBackToNow() {
        let now = date(18, 13, in: berlin)
        XCTAssertEqual(BookingLimit.clamped(day: date(20, 8, in: berlin), now: now, calendar: berlin), now)
        let yesterday = date(17, 8, in: berlin)
        XCTAssertEqual(BookingLimit.clamped(day: yesterday, now: now, calendar: berlin), yesterday)
    }

    /// Von heute nach vorn bleibt es derselbe Tag, die Seite Heute darf sich nicht neu ordnen.
    func testMovingForwardFromTodayChangesNothing() {
        let now = date(18, 13, in: berlin)
        let morning = date(18, 8, in: berlin)
        XCTAssertNil(BookingLimit.day(morning, movedBy: 1, now: now, calendar: berlin))
        XCTAssertNil(BookingLimit.day(morning, movedBy: 0, now: now, calendar: berlin))
        XCTAssertEqual(BookingLimit.day(morning, movedBy: -1, now: now, calendar: berlin), date(17, 8, in: berlin))
        XCTAssertEqual(BookingLimit.day(date(14, 8, in: berlin), movedBy: 7, now: now, calendar: berlin), now)
    }

    func testBookingTimestampForTomorrowIsToday() {
        let now = date(18, 13, 5, in: berlin)
        let stamp = BookingDay.timestamp(on: date(19, 9, in: berlin), now: now, calendar: berlin)
        XCTAssertEqual(stamp, now)
    }

    /// Auf Reisen gilt die Zeitzone des Geräts: Was in Berlin schon heute ist,
    /// ist in New York noch morgen.
    func testDeviceTimeZoneDecides() {
        let newYork = calendar("America/New_York")
        let now = date(18, 1, in: berlin) // 17.12., 19 Uhr in New York
        let day = date(18, 10, in: berlin) // 18.12., 4 Uhr in New York
        XCTAssertTrue(BookingLimit.allows(day: day, now: now, calendar: berlin))
        XCTAssertFalse(BookingLimit.allows(day: day, now: now, calendar: newYork))
    }

    func testTimestampToleranceKeepsSlightlyAheadClock() {
        let now = date(18, 13, in: berlin)
        let slightlyAhead = now.addingTimeInterval(90)
        XCTAssertEqual(BookingLimit.clamped(timestamp: slightlyAhead, now: now), slightlyAhead)
        XCTAssertEqual(BookingLimit.clamped(timestamp: now.addingTimeInterval(3600), now: now), now)
    }

    // MARK: - Gewohnheiten

    func testHabitCannotBeCheckedForTomorrowButOldFutureCheckCanBeUndone() throws {
        let context = ModelContext(try TestStore.inMemory())
        let habit = Habit(name: "Lesen")
        context.insert(habit)
        let now = date(18, 13, in: berlin)
        let tomorrow = date(19, 9, in: berlin)

        XCTAssertFalse(HabitCompletionStore.setDone(
            true, habit: habit, day: tomorrow, completions: [], in: context, calendar: berlin, now: now
        ))
        XCTAssertTrue(try context.fetch(FetchDescriptor<HabitCompletion>()).isEmpty)

        // Ein früher gebuchter Abschluss in der Zukunft bleibt und lässt sich zurücknehmen.
        let old = HabitCompletion(habitID: habit.id, day: tomorrow)
        context.insert(old)
        XCTAssertTrue(HabitCompletionStore.setDone(
            false, habit: habit, day: tomorrow, completions: [old], in: context, calendar: berlin, now: now
        ))
    }

    /// Kurz vor Mitternacht: Die Uhr ist schon beim nächsten Tag, das iPhone noch nicht.
    func testHabitCheckJustAfterMidnightOnAheadClockIsAccepted() throws {
        let context = ModelContext(try TestStore.inMemory())
        let habit = Habit(name: "Lesen")
        context.insert(habit)
        let now = date(18, 23, 58, in: berlin)
        let watchDay = date(19, 0, 1, in: berlin)
        XCTAssertTrue(HabitCompletionStore.setDone(
            true, habit: habit, day: watchDay, completions: [], in: context, calendar: berlin, now: now
        ))
    }

    // MARK: - Uhr

    func testWaterFromFastWatchIsBookedNow() throws {
        let context = ModelContext(try TestStore.inMemory())
        let request = WatchWaterRequest(milliliters: 250, createdAt: .now.addingTimeInterval(3 * 3600))
        let entry = try XCTUnwrap(WatchWaterIntake.book(request, in: context, defaults: UserDefaults(suiteName: UUID().uuidString)!).entry)
        XCTAssertLessThanOrEqual(entry.date, .now)
    }

    func testWeightFromFastWatchIsBookedNow() throws {
        let context = ModelContext(try TestStore.inMemory())
        let request = WatchWeightRequest(kilograms: 70, createdAt: .now.addingTimeInterval(3 * 3600))
        let entry = try XCTUnwrap(WatchWeightIntake.book(request, in: context).entry)
        XCTAssertLessThanOrEqual(entry.date, .now)
    }
}
