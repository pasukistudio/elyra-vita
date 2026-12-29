@testable import Elyra_Vita
import Foundation
import HealthKit
import SwiftData
import XCTest

/// Health-Automatik im Hintergrund ohne HealthKit: welche Kennzahlen beobachtet
/// werden, wann die Zustellung an- und ausgeht, Bündeln von Auslösungen und
/// Abhaken wie im Vordergrund.
@MainActor
final class HabitAutomationBackgroundTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var defaults: UserDefaults!
    private var suiteName = ""

    override func setUpWithError() throws {
        container = try AppModelContainer.make(storeURL: nil, inMemory: true)
        context = ModelContext(container)
        suiteName = "HabitAutomationBackgroundTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        context = nil
        container = nil
    }

    // MARK: - Fakes

    @MainActor
    private final class FakeObserver: HabitHealthObserving {
        private(set) var handlers: [HabitAutoMetric: @MainActor @Sendable (Error?) async -> Void] = [:]
        private(set) var started: [HabitAutoMetric] = []
        private(set) var stopped: [HabitAutoMetric] = []
        private(set) var enabled: [HabitAutoMetric: HKUpdateFrequency] = [:]
        private(set) var disabled: [HabitAutoMetric] = []
        private(set) var completions = 0
        var enableError: Error?

        func startObserving(
            _ metric: HabitAutoMetric,
            onUpdate: @escaping @MainActor @Sendable (Error?) async -> Void
        ) throws {
            started.append(metric)
            handlers[metric] = onUpdate
        }

        func stopObserving(_ metric: HabitAutoMetric) {
            stopped.append(metric)
            handlers[metric] = nil
        }

        func enableBackgroundDelivery(for metric: HabitAutoMetric, frequency: HKUpdateFrequency) async throws {
            if let enableError { throw enableError }
            enabled[metric] = frequency
        }

        func disableBackgroundDelivery(for metric: HabitAutoMetric) async throws {
            disabled.append(metric)
            enabled[metric] = nil
        }

        /// Wie `HKObserverQuery`: erst die Auswertung, dann der Abschluss.
        func fire(_ metric: HabitAutoMetric, error: Error? = nil) async {
            await handlers[metric]?(error)
            completions += 1
        }
    }

    @MainActor
    private final class FakeReader: HabitHealthReading {
        var values: [HabitAutoMetric: Double] = [:]
        var access: HabitHealthAccess = .requested
        private(set) var reads = 0
        private(set) var accessRequests = 0

        func access(for metric: HabitAutoMetric) async -> HabitHealthAccess { access }
        func requestReadAccess(for metric: HabitAutoMetric) async throws { accessRequests += 1 }

        func values(for metrics: Set<HabitAutoMetric>, on day: Date) async -> [HabitAutoMetric: Double] {
            reads += 1
            return values.filter { metrics.contains($0.key) }
        }
    }

    private struct Fixture {
        let delivery: HabitHealthBackgroundDelivery
        let observer: FakeObserver
        let reader: FakeReader
        let autoCheck: HabitAutoCheckService
    }

    private var reschedules = 0
    private var uploads = 0
    private var backgroundWork = 0

    private func makeDelivery(values: [HabitAutoMetric: Double] = [:]) -> Fixture {
        let observer = FakeObserver()
        let reader = FakeReader()
        reader.values = values
        let autoCheck = HabitAutoCheckService(reader: reader)
        autoCheck.reschedule = { [weak self] _ in self?.reschedules += 1 }
        let delivery = HabitHealthBackgroundDelivery(
            observer: observer,
            reader: reader,
            autoCheck: autoCheck,
            defaults: defaults,
            notificationCenter: NotificationCenter(),
            coalesceDelay: .milliseconds(50)
        )
        delivery.isProtectedDataAvailable = { true }
        delivery.beginBackgroundWork = { [weak self] _ in
            self?.backgroundWork += 1
            return { [weak self] in self?.backgroundWork -= 1 }
        }
        delivery.afterCheck = { [weak self] _ in self?.uploads += 1 }
        return Fixture(delivery: delivery, observer: observer, reader: reader, autoCheck: autoCheck)
    }

    @discardableResult
    private func makeHabit(_ name: String = "Gehen", metric: HabitAutoMetric? = .steps, target: Double = 8000) -> Habit {
        let habit = Habit(
            name: name,
            recurrence: .daily,
            anchorDate: Calendar.current.date(byAdding: .day, value: -30, to: .now) ?? .now
        )
        habit.autoMetricRaw = metric?.rawValue ?? ""
        habit.autoTarget = metric == nil ? 0 : target
        context.insert(habit)
        return habit
    }

    private func completions() throws -> [HabitCompletion] {
        try context.fetch(FetchDescriptor<HabitCompletion>())
    }

    // MARK: - Welche Kennzahlen

    func testObservesOnlyMetricsOfActiveHabitsWithAutomation() {
        makeHabit("Gehen", metric: .steps)
        makeHabit("Noch mal gehen", metric: .steps, target: 10000)
        makeHabit("Schlafen", metric: .sleepHours, target: 7)
        makeHabit("Ohne", metric: nil)
        let archived = makeHabit("Alt", metric: .activeEnergy, target: 500)
        archived.isArchived = true
        let noTarget = makeHabit("Ohne Ziel", metric: .workoutMinutes)
        noTarget.autoTarget = 0

        let habits = (try? context.fetch(FetchDescriptor<Habit>())) ?? []
        XCTAssertEqual(HabitHealthBackgroundDelivery.metricsToObserve(habits), [.steps, .sleepHours])
    }

    func testFrequencyIsHourlyExceptSleep() {
        XCTAssertEqual(HabitHealthBackgroundDelivery.frequency(for: .steps), .hourly)
        XCTAssertEqual(HabitHealthBackgroundDelivery.frequency(for: .activeEnergy), .hourly)
        XCTAssertEqual(HabitHealthBackgroundDelivery.frequency(for: .workoutMinutes), .hourly)
        XCTAssertEqual(HabitHealthBackgroundDelivery.frequency(for: .sleepHours), .immediate)
    }

    // MARK: - An und aus

    func testStartObservesAndEnablesDeliveryWithAccess() async throws {
        makeHabit("Gehen", metric: .steps)
        makeHabit("Schlafen", metric: .sleepHours, target: 7)
        try context.save()
        let fixture = makeDelivery()

        fixture.delivery.start(context: context)
        await fixture.delivery.update()

        XCTAssertEqual(fixture.delivery.observed, [.steps, .sleepHours])
        XCTAssertEqual(fixture.observer.enabled, [.steps: .hourly, .sleepHours: .immediate])
        XCTAssertEqual(fixture.delivery.delivered, [.steps, .sleepHours])
        XCTAssertEqual(fixture.reader.accessRequests, 0, "Nie selbst nach dem Leserecht fragen")
    }

    func testNoObservationWithoutAutomationOrAccess() async throws {
        makeHabit("Ohne", metric: nil)
        try context.save()
        let fixture = makeDelivery()
        fixture.delivery.start(context: context)
        await fixture.delivery.update()
        XCTAssertTrue(fixture.observer.started.isEmpty)

        makeHabit("Gehen", metric: .steps)
        try context.save()
        fixture.reader.access = .notRequested
        await fixture.delivery.update()
        XCTAssertTrue(fixture.observer.started.isEmpty, "Ohne Leserecht nichts beobachten")
        XCTAssertTrue(fixture.observer.enabled.isEmpty)
        XCTAssertEqual(fixture.reader.accessRequests, 0)

        fixture.reader.access = .requested
        await fixture.delivery.update()
        XCTAssertEqual(fixture.observer.started, [.steps])
        XCTAssertEqual(fixture.observer.enabled[.steps], .hourly)
    }

    func testRemovingAutomationStopsAndDisablesDelivery() async throws {
        let walk = makeHabit("Gehen", metric: .steps)
        let sleep = makeHabit("Schlafen", metric: .sleepHours, target: 7)
        try context.save()
        let fixture = makeDelivery()
        fixture.delivery.start(context: context)
        await fixture.delivery.update()

        walk.isArchived = true
        try context.save()
        await fixture.delivery.update()
        XCTAssertEqual(fixture.observer.stopped, [.steps])
        XCTAssertEqual(fixture.observer.disabled, [.steps])
        XCTAssertEqual(fixture.delivery.delivered, [.sleepHours])

        context.delete(sleep)
        try context.save()
        await fixture.delivery.update()
        XCTAssertTrue(fixture.delivery.observed.isEmpty)
        XCTAssertTrue(fixture.delivery.delivered.isEmpty)
        XCTAssertTrue(fixture.observer.enabled.isEmpty)
    }

    func testRelaunchObservesDeliveredMetricsImmediatelyAndDisablesObsolete() async throws {
        makeHabit("Gehen", metric: .steps)
        try context.save()
        // Voriger Start: Schritte und Schlaf wurden zugestellt.
        defaults.set(["sleepHours", "steps"], forKey: "habitHealthBackgroundDelivery.metrics")
        let fixture = makeDelivery()

        fixture.delivery.start(context: context)
        // Ohne Warten auf den Abgleich: Sonst ginge die weckende Auslösung verloren.
        XCTAssertEqual(fixture.observer.started, [.steps])

        await fixture.delivery.update()
        XCTAssertEqual(fixture.observer.disabled, [.sleepHours], "Schlaf braucht keine Gewohnheit mehr")
        XCTAssertEqual(fixture.observer.enabled, [.steps: .hourly], "Einmal je Start wieder einschalten")
        XCTAssertEqual(fixture.delivery.delivered, [.steps])
    }

    func testEnableFailureKeepsObservingAndRetriesNextLaunch() async throws {
        makeHabit("Gehen", metric: .steps)
        try context.save()
        let fixture = makeDelivery()
        fixture.observer.enableError = HealthKitError.unavailable

        fixture.delivery.start(context: context)
        await fixture.delivery.update()
        XCTAssertEqual(fixture.delivery.observed, [.steps], "Bei geöffneter App wirkt die Beobachtung trotzdem")
        XCTAssertTrue(fixture.delivery.delivered.isEmpty)

        fixture.observer.enableError = nil
        await fixture.delivery.update()
        XCTAssertEqual(fixture.observer.enabled[.steps], .hourly)
        XCTAssertEqual(fixture.delivery.delivered, [.steps])
    }

    // MARK: - Abhaken im Hintergrund

    func testBackgroundUpdateChecksLikeForeground() async throws {
        let walk = makeHabit("Gehen", metric: .steps)
        try context.save()
        let fixture = makeDelivery(values: [.steps: 9000])
        fixture.delivery.start(context: context)
        await fixture.delivery.update()

        await fixture.observer.fire(.steps)
        await fixture.delivery.afterCheckTask?.value

        let records = try completions()
        XCTAssertEqual(records.count, 1)
        XCTAssertTrue(records[0].isOn(.now))
        XCTAssertTrue(walk.isAutoChecked(on: .now))
        XCTAssertEqual(reschedules, 1, "Mitteilungen neu planen, angezeigte Erinnerung weg")
        XCTAssertEqual(uploads, 1)
        XCTAssertEqual(fixture.observer.completions, 1)
        XCTAssertEqual(backgroundWork, 0, "Hintergrundzeit wieder abgegeben")
        // Gespeichert: ein frischer Kontext sieht den Haken.
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<HabitCompletion>()), 1)

        // Weitere Auslösung am selben Tag: kein zweiter Haken, nichts neu geplant.
        await fixture.observer.fire(.steps)
        XCTAssertEqual(try completions().count, 1)
        XCTAssertEqual(reschedules, 1)
        XCTAssertEqual(uploads, 1)
    }

    func testBackgroundDoesNotRecheckHabitTheUserUnchecked() async throws {
        let walk = makeHabit("Gehen", metric: .steps)
        walk.noteManualUncheck(on: .now)
        try context.save()
        let fixture = makeDelivery(values: [.steps: 12000])
        fixture.delivery.start(context: context)
        await fixture.delivery.update()

        await fixture.observer.fire(.steps)
        XCTAssertTrue(try completions().isEmpty)
        XCTAssertEqual(reschedules, 0)
        XCTAssertEqual(uploads, 0)
    }

    func testGoalNotReachedChecksNothing() async throws {
        makeHabit("Gehen", metric: .steps)
        try context.save()
        let fixture = makeDelivery(values: [.steps: 4000])
        fixture.delivery.start(context: context)
        await fixture.delivery.update()

        await fixture.observer.fire(.steps)
        XCTAssertTrue(try completions().isEmpty)
        XCTAssertEqual(fixture.reader.reads, 1)
        XCTAssertEqual(fixture.observer.completions, 1)
    }

    // MARK: - Bündeln

    func testSimultaneousTriggersShareOneEvaluation() async throws {
        makeHabit("Gehen", metric: .steps)
        makeHabit("Brennen", metric: .activeEnergy, target: 500)
        try context.save()
        let fixture = makeDelivery(values: [.steps: 9000, .activeEnergy: 600])
        fixture.delivery.start(context: context)
        await fixture.delivery.update()

        let observer = fixture.observer
        async let first: Void = observer.fire(.steps)
        async let second: Void = observer.fire(.activeEnergy)
        async let third: Void = observer.fire(.steps)
        _ = await (first, second, third)

        XCTAssertEqual(fixture.delivery.runs, 1)
        XCTAssertEqual(fixture.reader.reads, 1)
        XCTAssertEqual(observer.completions, 3, "Jede Auslösung wird HealthKit gemeldet")
        XCTAssertEqual(try completions().count, 2)
        XCTAssertEqual(reschedules, 1)
    }

    // MARK: - Anfrage der Uhr

    /// Die Uhr fragt nach dem Stand: dieselbe Auswertung, bei gesperrtem iPhone
    /// ohne Lesen aus Apple Health.
    func testWatchRequestChecksOnceAndNeverReadsWhileLocked() async throws {
        makeHabit("Gehen", metric: .steps)
        try context.save()
        let fixture = makeDelivery(values: [.steps: 9000])
        var unlocked = false
        fixture.delivery.isProtectedDataAvailable = { unlocked }
        fixture.delivery.start(context: context)
        await fixture.delivery.update()

        await fixture.delivery.watchAskedForState()
        XCTAssertEqual(fixture.reader.reads, 0)
        XCTAssertTrue(fixture.delivery.deferredUntilUnlock)

        unlocked = true
        await fixture.delivery.watchAskedForState()
        await fixture.delivery.afterCheckTask?.value
        XCTAssertEqual(fixture.reader.reads, 1)
        XCTAssertEqual(try completions().count, 1)
        XCTAssertEqual(uploads, 1)
        XCTAssertEqual(backgroundWork, 0)
    }

    // MARK: - Fehler und Sperre

    func testObserverErrorCompletesWithoutEvaluation() async throws {
        makeHabit("Gehen", metric: .steps)
        try context.save()
        let fixture = makeDelivery(values: [.steps: 9000])
        fixture.delivery.start(context: context)
        await fixture.delivery.update()

        await fixture.observer.fire(.steps, error: HealthKitError.unavailable)
        XCTAssertEqual(fixture.observer.completions, 1)
        XCTAssertEqual(fixture.reader.reads, 0)
        XCTAssertTrue(try completions().isEmpty)
    }

    func testLockedDeviceDefersUntilUnlock() async throws {
        makeHabit("Gehen", metric: .steps)
        try context.save()
        let fixture = makeDelivery(values: [.steps: 9000])
        var unlocked = false
        fixture.delivery.isProtectedDataAvailable = { unlocked }
        fixture.delivery.start(context: context)
        await fixture.delivery.update()

        await fixture.observer.fire(.steps)
        XCTAssertEqual(fixture.observer.completions, 1, "Auch gesperrt sofort fertig melden")
        XCTAssertEqual(fixture.reader.reads, 0)
        XCTAssertTrue(fixture.delivery.deferredUntilUnlock)

        unlocked = true
        fixture.delivery.protectedDataBecameAvailable()
        for _ in 0 ..< 100 where fixture.delivery.runs == 0 {
            try await Task.sleep(for: .milliseconds(20))
        }
        await fixture.delivery.afterCheckTask?.value
        XCTAssertEqual(fixture.delivery.runs, 1)
        XCTAssertFalse(fixture.delivery.deferredUntilUnlock)
        XCTAssertEqual(try completions().count, 1)
    }
}
