import XCTest
@testable import Elyra_Vita

final class AnalysisHealthTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private func date(_ day: Int, hour: Double = 12, month: Int = 12) -> Date {
        let start = calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
        return start.addingTimeInterval(hour * 3600)
    }

    private func night(_ day: Int, from start: Double, to end: Double) -> DateInterval {
        DateInterval(start: date(day, hour: start), end: date(day, hour: end))
    }

    // MARK: - Schlaf

    func testSleepCountsForTheWakeUpDay() {
        // 23 Uhr am 8. bis 7 Uhr am 9.: 8 Stunden für den 9.
        let days = AnalysisHealth.sleepHours([night(9, from: -1, to: 7)], from: date(4), now: date(10), calendar: calendar)
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(days.first { $0.day == calendar.startOfDay(for: date(9)) }?.value ?? 0, 8, accuracy: 0.001)
        XCTAssertEqual(days.first { $0.day == calendar.startOfDay(for: date(8)) }?.value, 0)
    }

    func testSleepFromSeveralSourcesCountsOnce() {
        let intervals = [
            night(9, from: -1, to: 3), // Uhr: Kernschlaf 23–3 Uhr
            night(9, from: 3, to: 6), // Uhr: Tiefschlaf 3–6 Uhr
            night(9, from: -0.5, to: 6), // iPhone: 23:30–6 Uhr, überlappt
        ]
        let days = AnalysisHealth.sleepHours(intervals, from: date(9), now: date(9), calendar: calendar)
        XCTAssertEqual(days.map(\.value).first ?? 0, 7, accuracy: 0.001)
    }

    func testEveningSleepBelongsToNextMorning() {
        // Ab 18 Uhr zählt der Schlaf schon zur folgenden Nacht: 19–21 Uhr am 8. → 9.
        // Mittagsschlaf 14–15 Uhr am 8. → 8.
        let days = AnalysisHealth.sleepHours(
            [night(8, from: 19, to: 21), night(8, from: 14, to: 15)],
            from: date(8),
            now: date(9),
            calendar: calendar
        )
        XCTAssertEqual(days.map(\.value), [1, 2])
    }

    func testSleepAcrossTheWindowEdgeIsSplit() {
        // 17–19 Uhr am 8.: eine Stunde für den 8., eine für den 9.
        let days = AnalysisHealth.sleepHours([night(8, from: 17, to: 19)], from: date(8), now: date(9), calendar: calendar)
        XCTAssertEqual(days.map(\.value), [1, 1])
    }

    func testSleepOutsideTheRangeIsIgnored() {
        let days = AnalysisHealth.sleepHours(
            [night(1, from: -1, to: 7), night(20, from: -1, to: 7)],
            from: date(4),
            now: date(10),
            calendar: calendar
        )
        XCTAssertEqual(days.map(\.value).reduce(0, +), 0)
        XCTAssertNil(AnalysisCalculator.averageOfLoggedDays(days))
    }

    func testSleepAverageIgnoresNightsWithoutData() {
        let days = AnalysisHealth.sleepHours(
            [night(8, from: -1, to: 6), night(10, from: -1, to: 8)],
            from: date(4),
            now: date(10),
            calendar: calendar
        )
        XCTAssertEqual(AnalysisCalculator.averageOfLoggedDays(days) ?? 0, 8, accuracy: 0.001)
    }

    func testSleepQueryCoversTheNightBeforeTheFirstDay() {
        let interval = AnalysisHealth.sleepQueryInterval(from: date(4), now: date(10), calendar: calendar)
        XCTAssertEqual(interval.start, date(4, hour: -6))
        XCTAssertEqual(interval.end, date(10, hour: 18))
    }

    func testSleepOnTheNightTheClocksGoBack() {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        // In der Nacht zum 25.10.2026 wird die Uhr um 3 Uhr auf 2 Uhr gestellt.
        let bedtime = berlin.date(from: DateComponents(year: 2026, month: 10, day: 24, hour: 23))!
        let wake = berlin.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 7))!
        let days = AnalysisHealth.sleepHours(
            [DateInterval(start: bedtime, end: wake)],
            from: bedtime,
            now: wake,
            calendar: berlin
        )
        XCTAssertEqual(days.count, 2)
        XCTAssertEqual(days.map(\.value), [0, 9], "Die Nacht hat eine Stunde mehr und zählt zum Aufwachtag")
    }

    // MARK: - Schritte

    func testStepsAreFilledPerDay() {
        let values = [date(8, hour: 0): 4000.0, date(10, hour: 0): 9000, date(1, hour: 0): 12000]
        let days = AnalysisHealth.steps(values, from: date(4), now: date(10), calendar: calendar)
        XCTAssertEqual(days.map(\.value), [0, 0, 0, 0, 4000, 0, 9000])
        XCTAssertEqual(AnalysisCalculator.averageOfLoggedDays(days), 6500)
    }

    // MARK: - Zustand

    func testHealthStates() {
        let some = [AnalysisDay(day: date(9), value: 0), AnalysisDay(day: date(10), value: 120)]
        let none = [AnalysisDay(day: date(9), value: 0)]
        XCTAssertEqual(AnalysisHealthState.make(access: .unavailable, days: some), .unavailable)
        XCTAssertEqual(AnalysisHealthState.make(access: .notRequested, days: nil), .notRequested)
        XCTAssertEqual(AnalysisHealthState.make(access: .requested, days: nil), .loading)
        XCTAssertEqual(AnalysisHealthState.make(access: .requested, days: none), .empty)
        XCTAssertEqual(AnalysisHealthState.make(access: .requested, days: []), .empty)
        XCTAssertEqual(AnalysisHealthState.make(access: .requested, days: some), .data)
    }

    func testEmptyTextsPointToTheHealthApp() {
        for kind in AnalysisHealthKind.allCases {
            XCTAssertTrue(kind.emptyText.contains("„Teilen“ › „Apps“ › „Elyra Vita“"))
        }
    }

    // MARK: - Makros

    func testMacroSharesByEnergy() throws {
        // 100 g Eiweiß (400 kcal), 200 g Kohlenhydrate (800 kcal), 40 g Fett (360 kcal)
        let samples = [
            AnalysisMacroShares.Sample(date: date(9), protein: 60, carbohydrates: 120, fat: 20),
            AnalysisMacroShares.Sample(date: date(9, hour: 19), protein: 40, carbohydrates: 80, fat: 20),
        ]
        let shares = try XCTUnwrap(AnalysisMacroShares.make(samples, from: date(4), now: date(10), calendar: calendar))
        XCTAssertEqual(shares.protein, 400 / 1560, accuracy: 0.0001)
        XCTAssertEqual(shares.carbohydrates, 800 / 1560, accuracy: 0.0001)
        XCTAssertEqual(shares.fat, 360 / 1560, accuracy: 0.0001)
        XCTAssertEqual(shares.protein + shares.carbohydrates + shares.fat, 1, accuracy: 0.0001)
        XCTAssertEqual(shares.proteinGrams, 100)
    }

    func testMacroGramsAreAveragedOverDaysWithEntries() throws {
        let samples = [
            AnalysisMacroShares.Sample(date: date(5), protein: 80, carbohydrates: 0, fat: 0),
            AnalysisMacroShares.Sample(date: date(9), protein: 120, carbohydrates: 0, fat: 0),
            // Ohne Makros (nur Kalorien) zählt der Tag nicht mit.
            AnalysisMacroShares.Sample(date: date(10), protein: 0, carbohydrates: 0, fat: 0),
            // Vor dem Zeitraum.
            AnalysisMacroShares.Sample(date: date(1), protein: 500, carbohydrates: 0, fat: 0),
        ]
        let shares = try XCTUnwrap(AnalysisMacroShares.make(samples, from: date(4), now: date(10), calendar: calendar))
        XCTAssertEqual(shares.proteinGrams, 100)
        XCTAssertEqual(shares.protein, 1)
    }

    func testNoMacrosGiveNoShares() {
        XCTAssertNil(AnalysisMacroShares.make([], from: date(4), now: date(10), calendar: calendar))
        let caloriesOnly = [AnalysisMacroShares.Sample(date: date(9), protein: 0, carbohydrates: 0, fat: 0)]
        XCTAssertNil(AnalysisMacroShares.make(caloriesOnly, from: date(4), now: date(10), calendar: calendar))
    }
}
