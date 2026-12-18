import Foundation
import HealthKit

// MARK: - Leserecht

/// Stand der Leseberechtigung. HealthKit verrät nicht, ob Lesen erlaubt wurde,
/// nur ob schon gefragt wurde.
enum HealthReadAccess: Equatable {
    /// Apple Health gibt es hier nicht (oder es ist im Test aus).
    case unavailable
    /// Noch nicht gefragt.
    case notRequested
    /// Gefragt; ob erlaubt, zeigt sich erst an den Daten.
    case requested
}

extension HealthKitService {
    /// Ob für diese Typen schon nach dem Leserecht gefragt wurde.
    func readAccess(for types: Set<HKObjectType>) async -> HealthReadAccess {
        guard !Self.isDisabledForCurrentProcess, HKHealthStore.isHealthDataAvailable(), !types.isEmpty else {
            return .unavailable
        }
        let status = try? await healthStore.statusForAuthorizationRequest(toShare: [], read: types)
        return status == .unnecessary ? .requested : .notRequested
    }

    /// Fragt nur Leserechte an, keine Schreibrechte.
    func requestReadAccess(for types: Set<HKObjectType>) async throws {
        guard !Self.isDisabledForCurrentProcess else { return }
        guard HKHealthStore.isHealthDataAvailable(), !types.isEmpty else {
            throw HealthKitError.unavailable
        }
        try await healthStore.requestAuthorization(toShare: [], read: types)
    }
}

// MARK: - Zeitraum-Abfragen

extension HealthKitService {
    /// Schritte je Kalendertag in einer Sammelabfrage; Tage ohne Schritte fehlen.
    func dailySteps(from start: Date, to end: Date) async throws -> [Date: Double] {
        guard !Self.isDisabledForCurrentProcess, HKHealthStore.isHealthDataAvailable() else { return [:] }
        return try await dailyCumulativeValues(.stepCount, unit: .count(), from: start, to: end)
    }

    /// Alle Schlafphasen (ohne „im Bett“ und „wach“), die den Zeitraum berühren,
    /// in einer Abfrage. Überlappungen mehrerer Quellen bleiben erhalten; die
    /// Auswertung zählt sie nur einmal.
    func asleepIntervals(from start: Date, to end: Date) async throws -> [DateInterval] {
        guard !Self.isDisabledForCurrentProcess, HKHealthStore.isHealthDataAvailable(),
              let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis)
        else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))

        return try await withCheckedThrowingContinuation { continuation in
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
    }
}
