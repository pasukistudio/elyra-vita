@testable import Elyra_Vita
import Foundation
import SwiftData
import XCTest

/// Health-Automatik ohne HealthKit: Auswertung, Zurücknehmen, Tageswechsel,
/// Kennzahlen, Schlafberechnung und Editor-Prüfung.
@MainActor
final class HabitAutomationTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private let calendar = Calendar(identifier: .gregorian)
    /// Mittwoch, 10. Dezember 2025, 14 Uhr.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2025, month: 12, day: 10, hour: 14)) ?? .now
    }

    override func setUpWithError() throws {
        container = try AppModelContainer.make(storeURL: nil, inMemory: true)
        context = ModelContext(container)
    }

    override func tearDownWithError() throws {
        context = nil
        container = nil
    }

    // MARK: - Hilfen

    private func makeHabit(
        _ name: String = "Gehen",
        metric: HabitAutoMetric? = .steps,
        target: Double = 8000,
        recurrence: HabitRecurrence = .daily
    ) -> Habit {
        let habit = Habit(
            name: name,
            recurrence: recurrence,
            anchorDate: calendar.date(byAdding: .day, value: -30, to: now) ?? now
        )
        habit.autoMetricRaw = metric?.rawValue ?? ""
        habit.autoTarget = metric == nil ? 0 : target
        context.insert(habit)
        return habit
    }

    private func completions(for habit: Habit) throws -> [HabitCompletion] {
        try context.fetch(FetchDescriptor<HabitCompletion>()).filter { $0.habitID == habit.id }
    }

    private func apply(_ values: [HabitAutoMetric: Double], at date: Date? = nil) throws -> [Habit] {
        try HabitAutoCheck.apply(values: values, in: context, now: date ?? now, calendar: calendar)
    }

    // MARK: - Auswertung

    func testGoalReachedChecksHabitAndMarksSourceAuto() throws {
        let habit = makeHabit()
        let checked = try apply([.steps: 8000])
        XCTAssertEqual(checked.map(\.id), [habit.id])
        let records = try completions(for: habit)
        XCTAssertEqual(records.count, 1)
        XCTAssertTrue(calendar.isDate(records[0].day, inSameDayAs: now))
        XCTAssertTrue(habit.isAutoChecked(on: now, calendar: calendar))
    }

    func testGoalNotReachedLeavesHabitOpen() throws {
        let habit = makeHabit()
        XCTAssertTrue(try apply([.steps: 7999]).isEmpty)
        XCTAssertTrue(try apply([:]).isEmpty, "Ohne Wert aus Health nichts abhaken")
        XCTAssertTrue(try completions(for: habit).isEmpty)
        XCTAssertNil(habit.autoCheckedDay)
    }

    func testRepeatedEvaluationIsIdempotent() throws {
        let habit = makeHabit()
        XCTAssertEqual(try apply([.steps: 9000]).count, 1)
        XCTAssertTrue(try apply([.steps: 9000]).isEmpty)
        XCTAssertTrue(try apply([.steps: 12000]).isEmpty)
        XCTAssertEqual(try completions(for: habit).count, 1)
    }

    func testManualCompletionIsNotDuplicatedOrRelabeled() throws {
        let habit = makeHabit()
        context.insert(HabitCompletion(habitID: habit.id, day: now))
        XCTAssertTrue(try apply([.steps: 10000]).isEmpty)
        XCTAssertEqual(try completions(for: habit).count, 1)
        XCTAssertFalse(habit.isAutoChecked(on: now, calendar: calendar))
    }

    func testManualUncheckIsNotOverwrittenSameDay() throws {
        let habit = makeHabit()
        try apply([.steps: 9000])
        // Nutzer nimmt den Haken zurück (wie HabitsView, Heute und Uhr).
        try completions(for: habit).forEach(context.delete)
        habit.noteManualUncheck(on: now, now: now, calendar: calendar)
        XCTAssertTrue(habit.isAutoPaused(on: now, calendar: calendar))
        XCTAssertFalse(habit.isAutoChecked(on: now, calendar: calendar))

        let later = calendar.date(byAdding: .hour, value: 5, to: now) ?? now
        XCTAssertTrue(try apply([.steps: 15000], at: later).isEmpty)
        XCTAssertTrue(try completions(for: habit).isEmpty)
    }

    func testNextDayChecksAgainAfterPause() throws {
        let habit = makeHabit()
        habit.noteManualUncheck(on: now, now: now, calendar: calendar)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        XCTAssertEqual(try apply([.steps: 8500], at: tomorrow).count, 1)
        let records = try completions(for: habit)
        XCTAssertEqual(records.count, 1)
        XCTAssertTrue(calendar.isDate(records[0].day, inSameDayAs: tomorrow))
        XCTAssertTrue(habit.isAutoChecked(on: tomorrow, calendar: calendar))
        XCTAssertFalse(habit.isAutoChecked(on: now, calendar: calendar))
    }

    func testDayChangeCreatesSeparateCompletion() throws {
        let habit = makeHabit()
        XCTAssertEqual(try apply([.steps: 9000]).count, 1)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        XCTAssertTrue(try apply([.steps: 100], at: tomorrow).isEmpty)
        XCTAssertEqual(try apply([.steps: 8000], at: tomorrow).count, 1)
        XCTAssertEqual(try completions(for: habit).count, 2)
    }

    func testUncheckOnOtherDayDoesNotPauseToday() {
        let habit = makeHabit()
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        habit.noteManualUncheck(on: yesterday, now: now, calendar: calendar)
        XCTAssertNil(habit.autoPausedDay)
    }

    func testUncheckWithoutAutomationChangesNothing() {
        let habit = makeHabit(metric: nil)
        habit.noteManualUncheck(on: now, now: now, calendar: calendar)
        XCTAssertNil(habit.autoPausedDay)
    }

    func testEveryMetricUsesItsOwnValue() throws {
        let cases: [(HabitAutoMetric, Double, Double)] = [
            (.steps, 8000, 7999),
            (.activeEnergy, 500, 499),
            (.workoutMinutes, 30, 29.5),
            (.sleepHours, 7.5, 7.25),
        ]
        var habits: [HabitAutoMetric: Habit] = [:]
        for (metric, target, _) in cases {
            habits[metric] = makeHabit(metric.title, metric: metric, target: target)
        }
        XCTAssertTrue(try apply(Dictionary(uniqueKeysWithValues: cases.map { ($0.0, $0.2) })).isEmpty)

        // Nur der Schlaf erreicht sein Ziel; die anderen bleiben offen.
        let checked = try apply([.steps: 7999, .activeEnergy: 499, .workoutMinutes: 29, .sleepHours: 8])
        XCTAssertEqual(checked.map(\.id), [habits[.sleepHours]?.id])

        let all = try apply([.steps: 8000, .activeEnergy: 500, .workoutMinutes: 30, .sleepHours: 8])
        XCTAssertEqual(Set(all.map(\.id)), Set([.steps, .activeEnergy, .workoutMinutes].compactMap { habits[$0]?.id }))
    }

    func testNotDueArchivedOrWithoutMetricStayOpen() throws {
        // Fest an einem anderen Wochentag (Mittwoch = 4, hier nur Montag = 2).
        let monday = makeHabit("Montag", recurrence: .selectedDays)
        monday.selectedWeekdaysMask = 1 << (2 - 1)
        let archived = makeHabit("Archiv")
        archived.isArchived = true
        let manual = makeHabit("Ohne", metric: nil)
        // Wochenziel schon erreicht.
        let weekly = makeHabit("Woche", recurrence: .weekly)
        weekly.targetCount = 1
        let monday8 = calendar.date(from: DateComponents(year: 2025, month: 12, day: 8)) ?? now
        context.insert(HabitCompletion(habitID: weekly.id, day: monday8))

        XCTAssertTrue(try apply([.steps: 20000]).isEmpty)
        for habit in [monday, archived, manual] {
            XCTAssertTrue(try completions(for: habit).isEmpty, habit.name)
        }
        XCTAssertEqual(try completions(for: weekly).count, 1)
    }

    func testOpenWeeklyGoalCountsAutoCheck() throws {
        let weekly = makeHabit("Woche", recurrence: .weekly)
        weekly.targetCount = 3
        XCTAssertEqual(try apply([.steps: 9000]).count, 1)
    }

    // MARK: - Service mit Fake

    @MainActor
    private final class FakeReader: HabitHealthReading {
        var values: [HabitAutoMetric: Double] = [:]
        var access: HabitHealthAccess = .notRequested
        private(set) var requestedMetrics: [Set<HabitAutoMetric>] = []
        private(set) var accessRequests: [HabitAutoMetric] = []

        func access(for metric: HabitAutoMetric) async -> HabitHealthAccess { access }

        func requestReadAccess(for metric: HabitAutoMetric) async throws {
            accessRequests.append(metric)
            access = .requested
        }

        func values(for metrics: Set<HabitAutoMetric>, on day: Date) async -> [HabitAutoMetric: Double] {
            requestedMetrics.append(metrics)
            return values.filter { metrics.contains($0.key) }
        }
    }

    func testServiceReadsOnlyUsedMetricsAndSaves() async throws {
        let reader = FakeReader()
        reader.values = [.steps: 4200, .sleepHours: 8]
        let service = HabitAutoCheckService(reader: reader)
        let walk = makeHabit()
        _ = makeHabit("Schlafen", metric: .sleepHours, target: 7)
        try context.save()

        let count = await service.refresh(in: context, now: now, calendar: calendar)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(reader.requestedMetrics, [[.steps, .sleepHours]])
        XCTAssertTrue(reader.accessRequests.isEmpty, "Die Auswertung fragt nie selbst nach Rechten")
        XCTAssertEqual(service.value(for: .steps, on: now, calendar: calendar), 4200)
        XCTAssertNil(service.value(for: .steps, on: calendar.date(byAdding: .day, value: 1, to: now) ?? now, calendar: calendar))
        XCTAssertEqual(service.progressText(for: walk, on: now), "4.200 von 8.000 Schritten")

        // Gespeichert: ein frischer Kontext sieht den Haken.
        let fresh = ModelContext(container)
        XCTAssertEqual(try fresh.fetchCount(FetchDescriptor<HabitCompletion>()), 1)
        let second = await service.refresh(in: context, now: now, calendar: calendar)
        XCTAssertEqual(second, 0)
        XCTAssertEqual(try fresh.fetchCount(FetchDescriptor<HabitCompletion>()), 1)
    }

    func testServiceWithoutAutomationDoesNotTouchHealth() async throws {
        let reader = FakeReader()
        let service = HabitAutoCheckService(reader: reader)
        _ = makeHabit(metric: nil)
        try context.save()
        let count = await service.refresh(in: context, now: now, calendar: calendar)
        XCTAssertEqual(count, 0)
        XCTAssertTrue(reader.requestedMetrics.isEmpty)
    }

    func testServiceProgressTextForToday() async throws {
        let reader = FakeReader()
        reader.values = [.steps: 4200]
        let service = HabitAutoCheckService(reader: reader)
        let walk = makeHabit()
        try context.save()
        await service.refresh(in: context)
        XCTAssertEqual(service.progressText(for: walk, on: .now), "4.200 von 8.000 Schritten")
        let today = await service.todayValue(for: .steps)
        XCTAssertEqual(today, 4200)
    }

    // MARK: - Anzeige

    func testTextsAreGerman() {
        XCTAssertEqual(HabitAutoMetric.steps.progressText(value: 4200.9, target: 8000), "4.200 von 8.000 Schritten")
        XCTAssertEqual(HabitAutoMetric.activeEnergy.targetText(500), "500 kcal")
        XCTAssertEqual(HabitAutoMetric.workoutMinutes.progressText(value: 12, target: 30), "12 von 30 Minuten")
        XCTAssertEqual(HabitAutoMetric.sleepHours.progressText(value: 6.5, target: 7.5), "6,5 von 7,5 Stunden Schlaf")
        XCTAssertEqual(HabitAutoMetric.sleepHours.targetText(8), "8 Stunden")
    }

    // MARK: - Schlaf

    func testSleepMergesOverlapsAndClipsToNight() {
        let window = HabitSleep.window(for: now, calendar: calendar)
        let start = calendar.startOfDay(for: now)
        XCTAssertEqual(window.start, calendar.date(byAdding: .hour, value: -6, to: start))
        XCTAssertEqual(window.end, calendar.date(byAdding: .hour, value: 18, to: start))

        func at(_ hours: Double) -> Date { start.addingTimeInterval(hours * 3600) }
        let intervals = [
            DateInterval(start: at(-1), end: at(3)), // Uhr: 23–3 Uhr
            DateInterval(start: at(2), end: at(6.5)), // iPhone überlappt: 2–6:30
            DateInterval(start: at(-8), end: at(-5)), // vor dem Zeitraum: zählt ab 18 Uhr nur 1 h
            DateInterval(start: at(17), end: at(20)), // Abend: zählt bis 18 Uhr nur 1 h
        ]
        XCTAssertEqual(HabitSleep.asleepHours(intervals, within: window), 7.5 + 1 + 1, accuracy: 0.001)
        XCTAssertEqual(HabitSleep.asleepHours([], within: window), 0)
    }

    // MARK: - Editor

    func testEditorValidation() {
        for metric in HabitAutoMetric.allCases {
            XCTAssertNil(metric.validationMessage(for: metric.defaultTarget), metric.title)
            XCTAssertTrue(metric.range.contains(metric.defaultTarget))
            XCTAssertNotNil(metric.validationMessage(for: 0))
            XCTAssertNotNil(metric.validationMessage(for: metric.range.upperBound + metric.step))
            XCTAssertNotNil(metric.validationMessage(for: .nan))
        }
        XCTAssertEqual(
            HabitAutoMetric.steps.validationMessage(for: 100),
            "Ziel zwischen 500 Schritte und 50.000 Schritte."
        )
    }

    func testEditorConfigurationSetsClampsAndClearsAutomation() {
        let habit = makeHabit(metric: nil)
        func configuration(_ metric: HabitAutoMetric?, _ target: Double) -> HabitUpdateConfiguration {
            HabitUpdateConfiguration(
                name: habit.name, note: "", recurrence: .daily, weekdaysMask: 0, anchorDate: habit.anchorDate,
                targetCount: 1, preset: .morning, hour: 8, minute: 0, autoMetric: metric, autoTarget: target
            )
        }
        habit.update(with: configuration(.workoutMinutes, 45))
        XCTAssertEqual(habit.autoMetric, .workoutMinutes)
        XCTAssertEqual(habit.autoTarget, 45)

        habit.update(with: configuration(.sleepHours, 99))
        XCTAssertEqual(habit.autoTarget, 14)

        habit.autoPausedDay = now
        habit.update(with: configuration(.sleepHours, 14))
        XCTAssertNotNil(habit.autoPausedDay, "Unverändertes Ziel hebt die Pause nicht auf")
        habit.update(with: configuration(.steps, 9000))
        XCTAssertNil(habit.autoPausedDay)

        habit.update(with: configuration(nil, 9000))
        XCTAssertEqual(habit.autoMetricRaw, "")
        XCTAssertEqual(habit.autoTarget, 0)
        XCTAssertFalse(habit.hasHealthAutomation)
    }

    func testExistingUpdateCallersKeepAutomationOff() {
        let habit = Habit(name: "Wasser")
        habit.update(with: HabitUpdateConfiguration(
            name: "Wasser", note: "", recurrence: .daily, weekdaysMask: 0, anchorDate: .now,
            targetCount: 1, preset: .custom, hour: 9, minute: 0
        ))
        XCTAssertFalse(habit.hasHealthAutomation)
    }
}
