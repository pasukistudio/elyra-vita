import XCTest
@testable import Elyra_Vita

final class AnalysisCalculatorTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private func date(_ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    func testDailyTotalsFillsEmptyDaysAndSumsPerDay() {
        let samples = [(date(8), 250.0), (date(8, hour: 18), 500.0), (date(10), 300.0)]
        let days = AnalysisCalculator.dailyTotals(samples, range: .week, now: date(10), calendar: calendar)
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(days.first?.day, calendar.startOfDay(for: date(4)))
        XCTAssertEqual(days.map(\.value), [0, 0, 0, 0, 750, 0, 300])
    }

    func testSamplesOutsideTheRangeAreIgnored() {
        let days = AnalysisCalculator.dailyTotals([(date(1), 999)], range: .week, now: date(10), calendar: calendar)
        XCTAssertEqual(days.map(\.value).reduce(0, +), 0)
    }

    func testAllStartsAtEarliestEntry() {
        let days = AnalysisCalculator.dailyTotals([(date(7), 1), (date(9), 2)], range: .all, now: date(10), calendar: calendar)
        XCTAssertEqual(days.count, 4)
        XCTAssertEqual(days.map(\.value), [1, 0, 2, 0])
    }

    func testAverageIgnoresEmptyDays() {
        let days = AnalysisCalculator.dailyTotals([(date(9), 2000), (date(10), 1000)], range: .week, now: date(10), calendar: calendar)
        XCTAssertEqual(AnalysisCalculator.averageOfLoggedDays(days), 1500)
        XCTAssertEqual(AnalysisCalculator.loggedDayCount(days), 2)
        XCTAssertNil(AnalysisCalculator.averageOfLoggedDays([]))
    }

    func testWeightUsesLatestValuePerDayAndComputesChange() {
        let samples = [(date(5, hour: 8), 106.0), (date(5, hour: 20), 105.8), (date(10), 105.0)]
        let series = AnalysisCalculator.weightSeries(samples, range: .week, now: date(10), calendar: calendar)
        XCTAssertEqual(series.map(\.value), [105.8, 105.0])
        XCTAssertEqual(AnalysisCalculator.change(series)!, -0.8, accuracy: 0.0001)
        XCTAssertNil(AnalysisCalculator.change(Array(series.prefix(1))))
    }

    func testWeeklyAggregationAveragesLoggedDaysOrSums() {
        let days = [
            AnalysisDay(day: calendar.startOfDay(for: date(7)), value: 100),
            AnalysisDay(day: calendar.startOfDay(for: date(8)), value: 0),
            AnalysisDay(day: calendar.startOfDay(for: date(9)), value: 300),
            AnalysisDay(day: calendar.startOfDay(for: date(14)), value: 50)
        ]
        let average = AnalysisCalculator.weekly(days, mode: .averageOfLoggedDays, calendar: calendar)
        XCTAssertEqual(average.map(\.value), [200, 50])
        let sum = AnalysisCalculator.weekly(days, mode: .sum, calendar: calendar)
        XCTAssertEqual(sum.map(\.value), [400, 50])
    }
}
