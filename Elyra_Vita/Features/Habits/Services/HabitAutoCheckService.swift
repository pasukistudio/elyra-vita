import Foundation
import HealthKit
import Observation
import OSLog
import SwiftData

// MARK: - Zugriff auf Apple Health

/// Stand der Leseberechtigung für eine Kennzahl. HealthKit verrät nicht, ob
/// Lesen erlaubt wurde, nur ob schon gefragt wurde.
enum HabitHealthAccess: Equatable {
    /// Apple Health gibt es hier nicht (oder es ist im Test aus).
    case unavailable
    /// Noch nicht gefragt.
    case notRequested
    /// Gefragt; ob erlaubt, zeigt sich erst an den Daten.
    case requested
}

/// Schnittstelle zu Apple Health für die Automatik, damit die Auswertung ohne
/// HealthKit getestet werden kann.
@MainActor
protocol HabitHealthReading {
    func access(for metric: HabitAutoMetric) async -> HabitHealthAccess
    func requestReadAccess(for metric: HabitAutoMetric) async throws
    /// Tageswerte der Kennzahlen; fehlende Werte fehlen im Ergebnis.
    func values(for metrics: Set<HabitAutoMetric>, on day: Date) async -> [HabitAutoMetric: Double]
}

// MARK: - HealthKit

extension HabitAutoMetric {
    /// Datentyp in Apple Health, den die Kennzahl nur liest.
    var healthObjectType: HKObjectType? {
        switch self {
        case .steps: HKObjectType.quantityType(forIdentifier: .stepCount)
        case .activeEnergy: HKObjectType.quantityType(forIdentifier: .activeEnergyBurned)
        case .workoutMinutes: HKObjectType.quantityType(forIdentifier: .appleExerciseTime)
        case .sleepHours: HKObjectType.categoryType(forIdentifier: .sleepAnalysis)
        }
    }
}

extension HealthKitService: HabitHealthReading {
    func access(for metric: HabitAutoMetric) async -> HabitHealthAccess {
        guard !Self.isDisabledForCurrentProcess, HKHealthStore.isHealthDataAvailable(),
              let type = metric.healthObjectType
        else { return .unavailable }
        let status = try? await healthStore.statusForAuthorizationRequest(toShare: [], read: [type])
        return status == .unnecessary ? .requested : .notRequested
    }

    /// Fragt nur das Leserecht der einen Kennzahl an, keine Schreibrechte.
    func requestReadAccess(for metric: HabitAutoMetric) async throws {
        guard !Self.isDisabledForCurrentProcess else { return }
        guard HKHealthStore.isHealthDataAvailable(), let type = metric.healthObjectType else {
            throw HealthKitError.unavailable
        }
        try await healthStore.requestAuthorization(toShare: [], read: [type])
    }

    func values(for metrics: Set<HabitAutoMetric>, on day: Date) async -> [HabitAutoMetric: Double] {
        guard !Self.isDisabledForCurrentProcess, HKHealthStore.isHealthDataAvailable() else { return [:] }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [:] }

        var result: [HabitAutoMetric: Double] = [:]
        for metric in metrics {
            let value: Double?
            switch metric {
            case .steps:
                value = try? await cumulativeValue(.stepCount, unit: .count(), start: start, end: end)
            case .activeEnergy:
                value = try? await cumulativeValue(.activeEnergyBurned, unit: .kilocalorie(), start: start, end: end)
            case .workoutMinutes:
                value = try? await cumulativeValue(.appleExerciseTime, unit: .minute(), start: start, end: end)
            case .sleepHours:
                value = try? await sleepHours(on: day)
            }
            if let value { result[metric] = value }
        }
        return result
    }

    /// Schlaf der Nacht, die an diesem Morgen endet; nil ohne Einträge.
    private func sleepHours(on day: Date) async throws -> Double? {
        guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else { return nil }
        let window = HabitSleep.window(for: day)
        let predicate = HKQuery.predicateForSamples(withStart: window.start, end: window.end, options: [])
        let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))

        let intervals: [DateInterval] = try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let intervals = (samples ?? [])
                    .compactMap { $0 as? HKCategorySample }
                    .filter { asleep.contains($0.value) && $0.endDate > $0.startDate }
                    .map { DateInterval(start: $0.startDate, end: $0.endDate) }
                continuation.resume(returning: intervals)
            }
            self.healthStore.execute(query)
        }
        guard !intervals.isEmpty else { return nil }
        return HabitSleep.asleepHours(intervals, within: window)
    }
}

// MARK: - Auswertung beim Öffnen

/// Liest beim Öffnen der App, beim Zurückkehren und beim Laden von Heute und
/// Planen die heutigen Health-Werte und hakt erreichte Ziele ab. Keine
/// Hintergrund-Zustellung: Ohne geöffnete App passiert nichts.
@MainActor
@Observable
final class HabitAutoCheckService {
    static let shared = HabitAutoCheckService(reader: HealthKitService.shared)

    @ObservationIgnored private let reader: any HabitHealthReading
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private let logger = Logger.vita("HabitAuto")

    /// Zuletzt gelesene Werte und ihr Tag; nur für die Anzeige.
    private(set) var values: [HabitAutoMetric: Double] = [:]
    private(set) var valuesDay: Date?

    init(reader: any HabitHealthReading) {
        self.reader = reader
    }

    /// Wert der Kennzahl an diesem Tag, wenn er gelesen wurde.
    func value(for metric: HabitAutoMetric, on day: Date, calendar: Calendar = .current) -> Double? {
        guard let valuesDay, calendar.isDate(valuesDay, inSameDayAs: day) else { return nil }
        return values[metric]
    }

    /// Fortschrittstext für die Anzeige, z. B. „4.200 von 8.000 Schritten“.
    func progressText(for habit: Habit, on day: Date) -> String? {
        guard habit.hasHealthAutomation, let metric = habit.autoMetric else { return nil }
        guard let value = value(for: metric, on: day) else { return nil }
        return metric.progressText(value: value, target: habit.autoTarget)
    }

    func access(for metric: HabitAutoMetric) async -> HabitHealthAccess {
        await reader.access(for: metric)
    }

    func requestReadAccess(for metric: HabitAutoMetric) async throws {
        try await reader.requestReadAccess(for: metric)
    }

    /// Heutiger Wert einer Kennzahl für die Vorschau im Editor.
    func todayValue(for metric: HabitAutoMetric, now: Date = .now) async -> Double? {
        await reader.values(for: [metric], on: now)[metric]
    }

    /// Liest die Werte und hakt ab. Liefert die Zahl neuer Haken. Läuft schon
    /// eine Auswertung, wird danach eine weitere angehängt (die Werte können
    /// sich inzwischen geändert haben) und auf deren Ende gewartet. So geht
    /// kein Abschluss verloren, und der Aufrufer sieht die Haken sofort.
    @discardableResult
    func refresh(in context: ModelContext, now: Date = .now, calendar: Calendar = .current) async -> Int {
        if isRunning {
            rerunRequested = true
            return await withCheckedContinuation { waiters.append($0) }
        }
        isRunning = true
        defer {
            isRunning = false
            let waiting = waiters
            waiters = []
            for waiter in waiting { waiter.resume(returning: lastTotal) }
        }

        var total = 0
        repeat {
            rerunRequested = false
            total += await evaluate(in: context, now: now, calendar: calendar)
        } while rerunRequested
        lastTotal = total
        return total
    }

    /// Wie `refresh`, plant bei neuen Haken aber die Mitteilungen neu, damit für
    /// abgehakte Gewohnheiten keine Erinnerung mehr kommt.
    @discardableResult
    func refreshAndReschedule(in context: ModelContext, now: Date = .now, calendar: Calendar = .current) async -> Int {
        let checked = await refresh(in: context, now: now, calendar: calendar)
        if checked > 0 { await reschedule(context) }
        return checked
    }

    @ObservationIgnored var reschedule: @MainActor (ModelContext) async -> Void = { context in
        let habits = (try? context.fetch(FetchDescriptor<Habit>())) ?? []
        let completions = (try? context.fetch(FetchDescriptor<HabitCompletion>())) ?? []
        _ = await HabitNotificationService.synchronize(habits: habits, completions: completions)
    }

    @ObservationIgnored private var rerunRequested = false
    @ObservationIgnored private var lastTotal = 0
    @ObservationIgnored private var waiters: [CheckedContinuation<Int, Never>] = []

    private func evaluate(in context: ModelContext, now: Date, calendar: Calendar) async -> Int {
        let metrics = Set(
            ((try? context.fetch(FetchDescriptor<Habit>())) ?? [])
                .filter { !$0.isArchived && $0.hasHealthAutomation }
                .compactMap(\.autoMetric)
        )
        guard !metrics.isEmpty else {
            values = [:]
            valuesDay = nil
            return 0
        }

        let fetched = await reader.values(for: metrics, on: now)
        values = fetched
        valuesDay = calendar.startOfDay(for: now)

        // Fremde offene Änderungen zuerst sichern: ein `rollback` unten soll nur
        // die eigenen Haken verwerfen.
        if context.hasChanges {
            do {
                try context.save()
            } catch {
                logger.error("Offene Änderungen nicht gespeichert: \(error.localizedDescription, privacy: .public)")
                return 0
            }
        }

        do {
            // Nach dem Warten neu lesen: Der Nutzer kann inzwischen abgehakt haben.
            let checked = try HabitAutoCheck.apply(values: fetched, in: context, now: now, calendar: calendar)
            guard !checked.isEmpty else { return 0 }
            try context.save()
            return checked.count
        } catch {
            context.rollback()
            logger.error("Automatisches Abhaken nicht gespeichert: \(error.localizedDescription, privacy: .public)")
            return 0
        }
    }
}
