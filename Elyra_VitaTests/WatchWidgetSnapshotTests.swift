import Foundation
import XCTest
@testable import Elyra_Vita

final class WatchWidgetSnapshotTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private let calendar = Calendar.current
    private var today: Date { calendar.startOfDay(for: .now) }
    private var tomorrow: Date { calendar.date(byAdding: .day, value: 1, to: today)! }

    override func setUp() {
        super.setUp()
        suite = "WatchWidgetSnapshotTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testNothingLoadedYet() {
        let snapshot = WatchWidgetStorage.load(from: defaults)
        XCTAssertNil(snapshot.water(on: .now))
        XCTAssertNil(snapshot.habits(on: .now))
    }

    func testWaterFromAnotherDayCountsZeroButKeepsGoal() {
        let snapshot = WatchWidgetSnapshot(water: .init(day: today, totalMilliliters: 900, goalMilliliters: 2500))
        XCTAssertEqual(snapshot.water(on: .now)?.totalMilliliters, 900)
        XCTAssertEqual(snapshot.water(on: tomorrow)?.totalMilliliters, 0)
        XCTAssertEqual(snapshot.water(on: tomorrow)?.goalMilliliters, 2500)
    }

    func testHabitsFromAnotherDayAreNotLoaded() {
        let snapshot = WatchWidgetSnapshot(habits: .init(day: today, items: [
            .init(name: "Lesen", isDone: true), .init(name: "Dehnen", isDone: false),
        ]))
        XCTAssertEqual(snapshot.habits(on: .now)?.doneCount, 1)
        XCTAssertEqual(snapshot.habits(on: .now)?.openNames, ["Dehnen"])
        XCTAssertNil(snapshot.habits(on: tomorrow))
    }

    func testUpdateReportsOnlyRealChangesAndKeepsOtherPart() {
        let water = WatchWidgetSnapshot.Water(day: today, totalMilliliters: 250, goalMilliliters: nil)
        XCTAssertTrue(WatchWidgetStorage.update(in: defaults) { $0.water = water })
        XCTAssertFalse(WatchWidgetStorage.update(in: defaults) { $0.water = water })
        XCTAssertTrue(WatchWidgetStorage.update(in: defaults) { $0.habits = .init(day: today, items: []) })
        XCTAssertEqual(WatchWidgetStorage.load(from: defaults).water, water)
    }

    // MARK: - Jetzt dran

    private func berlin() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func at(_ hour: Int, _ minute: Int = 0, dayOffset: Int = 0, in calendar: Calendar) -> Date {
        let day = calendar.date(from: DateComponents(year: 2027, month: 3, day: 10 + dayOffset))!
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    private func habits(_ calendar: Calendar, _ items: [WatchWidgetSnapshot.Habit]) -> WatchWidgetSnapshot.Habits {
        .init(day: at(0, in: calendar), items: items, hasTimes: true)
    }

    func testOnlyDueOrWithinThirtyMinutesCountsAsNow() {
        let calendar = berlin()
        let day = habits(calendar, [
            .init(name: "Vitamine", isDone: false, minutes: 8 * 60),
            .init(name: "Lesen", isDone: true, minutes: 7 * 60),
            .init(name: "Dehnen", isDone: false, minutes: 18 * 60),
        ])

        // 7:29: Vitamine erst ab 7:30 dran.
        let early = HabitGlance(habits: day, at: at(7, 29, in: calendar), calendar: calendar)
        XCTAssertEqual(early.state, .next(.init(name: "Vitamine", isDone: false, minutes: 480), minute: 480))
        XCTAssertEqual(early.nowCount, 0)

        let soon = HabitGlance(habits: day, at: at(7, 30, in: calendar), calendar: calendar)
        XCTAssertEqual(soon.state, .now([.init(name: "Vitamine", isDone: false, minutes: 480)]))

        // Überfälliges bleibt dran; Dehnen um 18 Uhr zählt nicht mit.
        let noon = HabitGlance(habits: day, at: at(12, in: calendar), calendar: calendar)
        XCTAssertEqual(noon.nowCount, 1)
        XCTAssertEqual(noon.done, 1)
        XCTAssertEqual(noon.total, 3)
    }

    func testQuietStateShowsNextTimedHabit() {
        let calendar = berlin()
        let day = habits(calendar, [
            .init(name: "Vitamine", isDone: true, minutes: 8 * 60),
            .init(name: "Tagebuch", isDone: false),
            .init(name: "Dehnen", isDone: false, minutes: 17 * 60),
        ])
        let glance = HabitGlance(habits: day, at: at(14, in: calendar), calendar: calendar)
        XCTAssertEqual(glance.state, .next(.init(name: "Dehnen", isDone: false, minutes: 1020), minute: 1020))
    }

    func testHabitsWithoutTimeAreDueFromSixInTheEvening() {
        let calendar = berlin()
        let day = habits(calendar, [
            .init(name: "Tagebuch", isDone: false),
            .init(name: "Lesen", isDone: false, minutes: 21 * 60),
        ])
        let afternoon = HabitGlance(habits: day, at: at(17, 59, in: calendar), calendar: calendar)
        XCTAssertEqual(afternoon.state, .next(.init(name: "Tagebuch", isDone: false), minute: 18 * 60))

        let evening = HabitGlance(habits: day, at: at(18, in: calendar), calendar: calendar)
        XCTAssertEqual(evening.state, .now([.init(name: "Tagebuch", isDone: false)]))

        // Zeitlose stehen hinter denen mit Uhrzeit.
        let late = HabitGlance(habits: day, at: at(21, in: calendar), calendar: calendar)
        XCTAssertEqual(late.state, .now([
            .init(name: "Lesen", isDone: false, minutes: 1260), .init(name: "Tagebuch", isDone: false),
        ]))
    }

    func testAllDoneNothingDueAndNotLoaded() {
        let calendar = berlin()
        let done = habits(calendar, [.init(name: "Lesen", isDone: true, minutes: 480)])
        XCTAssertEqual(HabitGlance(habits: done, at: at(9, in: calendar), calendar: calendar).state, .allDone)
        XCTAssertEqual(HabitGlance(habits: habits(calendar, []), at: at(9, in: calendar), calendar: calendar).state, .nothingDue)
        XCTAssertEqual(HabitGlance(habits: nil, at: at(9, in: calendar), calendar: calendar).state, .notLoaded)
    }

    func testOlderSnapshotWithoutTimesCountsAllOpenAsNow() throws {
        let calendar = berlin()
        // So hat eine ältere Version den Stand gespeichert.
        let json = #"{"habits":{"day":0,"items":[{"name":"Lesen","isDone":false},{"name":"Dehnen","isDone":true}]}}"#
        let snapshot = try JSONDecoder().decode(WatchWidgetSnapshot.self, from: Data(json.utf8))
        let stored = try XCTUnwrap(snapshot.habits)
        XCTAssertNil(stored.hasTimes)
        let glance = HabitGlance(habits: stored, at: at(6, in: calendar), calendar: calendar)
        XCTAssertEqual(glance.state, .now([.init(name: "Lesen", isDone: false)]))
    }

    func testNextDayPlanAppliesAfterMidnight() {
        let calendar = berlin()
        var day = habits(calendar, [.init(name: "Lesen", isDone: true, minutes: 480)])
        day.nextDay = at(0, dayOffset: 1, in: calendar)
        day.nextItems = [.init(name: "Lesen", isDone: false, minutes: 480)]
        let snapshot = WatchWidgetSnapshot(habits: day)

        XCTAssertEqual(snapshot.habits(on: at(23, in: calendar), calendar: calendar)?.doneCount, 1)
        let morning = snapshot.habits(on: at(6, dayOffset: 1, in: calendar), calendar: calendar)
        XCTAssertEqual(morning?.doneCount, 0)
        XCTAssertEqual(morning?.hasTimes, true)
        XCTAssertNil(snapshot.habits(on: at(6, dayOffset: 2, in: calendar), calendar: calendar))
    }

    func testTimelineChangesWhenHabitsBecomeDueAndAtMidnight() {
        let calendar = berlin()
        var day = habits(calendar, [
            .init(name: "Vitamine", isDone: false, minutes: 8 * 60),
            .init(name: "Lesen", isDone: true, minutes: 9 * 60),
            .init(name: "Dehnen", isDone: false, minutes: 18 * 60),
            .init(name: "Tagebuch", isDone: false),
            .init(name: "Früh", isDone: false, minutes: 10),
        ])
        day.nextDay = at(0, dayOffset: 1, in: calendar)
        day.nextItems = [.init(name: "Vitamine", isDone: false, minutes: 8 * 60)]
        let snapshot = WatchWidgetSnapshot(habits: day)

        let dates = HabitGlance.changeDates(for: snapshot, after: at(9, in: calendar), calendar: calendar)
        XCTAssertEqual(dates, [
            at(17, 30, in: calendar), // Dehnen
            at(18, in: calendar), // ohne Uhrzeit
            at(19, in: calendar), // beide verpasst
            at(0, dayOffset: 1, in: calendar), // Mitternacht
            at(7, 30, dayOffset: 1, in: calendar), // Vitamine morgen
            at(9, dayOffset: 1, in: calendar), // morgen verpasst
        ])

        // Ohne Plan für morgen bleibt nur Mitternacht.
        let empty = WatchWidgetSnapshot(habits: habits(calendar, []))
        XCTAssertEqual(HabitGlance.changeDates(for: empty, after: at(9, in: calendar), calendar: calendar),
                       [at(0, dayOffset: 1, in: calendar)])
    }

    func testUrgencyForSmartStack() {
        let calendar = berlin()
        let day = habits(calendar, [
            .init(name: "Vitamine", isDone: false, minutes: 8 * 60),
            .init(name: "Lesen", isDone: true, minutes: 12 * 60),
        ])
        func urgency(_ hour: Int, _ minute: Int = 0) -> HabitUrgency {
            HabitUrgency(habits: day, at: at(hour, minute, in: calendar), calendar: calendar)
        }
        XCTAssertEqual(urgency(7, 29), .none)
        XCTAssertEqual(urgency(7, 30), .due)
        XCTAssertEqual(urgency(8, 59), .due)
        XCTAssertEqual(urgency(9), .missed)
        XCTAssertEqual(urgency(12), .missed) // Erledigtes zählt nicht.

        XCTAssertEqual(
            HabitUrgency.dueIntervals(for: WatchWidgetSnapshot(habits: day), after: at(6, in: calendar), calendar: calendar),
            [DateInterval(start: at(7, 30, in: calendar), end: at(9, in: calendar))]
        )
        XCTAssertEqual(
            HabitUrgency.dueIntervals(for: WatchWidgetSnapshot(habits: day), after: at(10, in: calendar), calendar: calendar),
            []
        )
    }

    func testSortingPutsNowFirstThenLaterThenDone() {
        let items: [(String, Bool, Int?)] = [
            ("Erledigt", true, 7 * 60), ("Abends", false, 20 * 60), ("Ohne", false, nil),
            ("Morgens", false, 8 * 60), ("Mittags", false, 12 * 60),
        ]
        let sorted = HabitAgenda.sorted(items, atMinute: 12 * 60, isDone: \.1, minutes: \.2).map(\.0)
        XCTAssertEqual(sorted, ["Morgens", "Mittags", "Abends", "Ohne", "Erledigt"])
    }

    func testReadsClockTextOfOlderStates() {
        XCTAssertEqual(HabitAgenda.minutes(fromClockText: "08:00"), 480)
        XCTAssertEqual(HabitAgenda.minutes(fromClockText: "20:15"), 1215)
        XCTAssertEqual(HabitAgenda.minutes(fromClockText: "8:30 PM"), 1230)
        XCTAssertEqual(HabitAgenda.minutes(fromClockText: "12:05\u{202F}AM"), 5)
        XCTAssertNil(HabitAgenda.minutes(fromClockText: "Keine Erinnerung"))
        XCTAssertEqual(WatchHabitItem(id: UUID(), name: "A", isDone: false, time: "07:45").clockMinutes, 465)
        XCTAssertEqual(WatchHabitItem(id: UUID(), name: "A", isDone: false, time: "07:45", minutes: 500).clockMinutes, 500)
    }

    func testRouteURLRoundTrip() {
        for route in WatchRoute.allCases {
            XCTAssertEqual(WatchRoute(url: route.url), route)
        }
        XCTAssertNil(WatchRoute(url: URL(string: "https://wasser")!))
        XCTAssertNil(WatchRoute(url: URL(string: "elyravita-watch://unbekannt")!))
    }
}
