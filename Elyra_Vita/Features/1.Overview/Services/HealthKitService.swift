import Foundation
import HealthKit

// MARK: - HealthKit-Service

/// Kapselt Berechtigungsanfrage und Tagesabfragen gegenüber Apple Health.
@MainActor
final class HealthKitService {
    static let shared = HealthKitService()

    /// Verhindert HealthKit-Aufrufe in isolierten Tests und Previews.
    static var isDisabledForCurrentProcess: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["XCTestConfigurationFilePath"] != nil ||
            environment["XCInjectBundleInto"] != nil ||
            environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1" ||
            environment["ELYRA_VITA_DISABLE_HEALTHKIT"] == "YES" ||
            ProcessInfo.processInfo.arguments.contains("--disable-healthkit")
    }

    // MARK: - Abhängigkeiten

    private let healthStore = HKHealthStore()

    private init() {}

    // MARK: - Berechtigungen

    /// Liefert die HealthKit-Datentypen, die die Übersicht nur lesen möchte.
    private var readTypes: Set<HKObjectType> {
        let identifiers: [HKQuantityTypeIdentifier] = [
            .stepCount,
            .distanceWalkingRunning,
            .activeEnergyBurned,
            .basalEnergyBurned,
            .bodyMass,
            .dietaryProtein,
            .dietaryCarbohydrates,
            .dietaryFatTotal
        ]

        return Set(identifiers.compactMap { HKObjectType.quantityType(forIdentifier: $0) })
    }

    /// Datentypen, die die App nach Apple Health schreibt.
    private var shareTypes: Set<HKSampleType> {
        Set([
            HKObjectType.quantityType(forIdentifier: .bodyMass),
            HKObjectType.quantityType(forIdentifier: .dietaryWater)
        ].compactMap { $0 })
    }

    func requestAuthorization() async throws {
        guard !Self.isDisabledForCurrentProcess else { return }

        guard HKHealthStore.isHealthDataAvailable() else {
            throw HealthKitError.unavailable
        }

        try await healthStore.requestAuthorization(toShare: shareTypes, read: readTypes)
    }
}

// MARK: - HealthKit-Abfragen

extension HealthKitService {
    /// Lädt die vollständigen Tageswerte eines Zeitraums in wenigen
    /// StatisticsCollectionQueries. Dadurch muss ein Jahreschart nicht nur
    /// einzelne Stichprobentage abfragen.
    func dailyMetrics(from start: Date, to end: Date) async throws -> [Date: HealthMetrics] {
        guard !Self.isDisabledForCurrentProcess else { return [:] }

        let values = await dailyHealthValues(from: start, to: end)
        return makeDailyMetrics(from: start, to: end, values: values)
    }

    private func dailyHealthValues(from start: Date, to end: Date) async -> DailyHealthValues {
        async let steps = dailyCumulativeValues(
            .stepCount,
            unit: .count(),
            from: start,
            to: end
        )
        async let distance = dailyCumulativeValues(
            .distanceWalkingRunning,
            unit: .meterUnit(with: .kilo),
            from: start,
            to: end
        )
        async let activeEnergy = dailyCumulativeValues(
            .activeEnergyBurned,
            unit: .kilocalorie(),
            from: start,
            to: end
        )
        async let basalEnergy = dailyCumulativeValues(
            .basalEnergyBurned,
            unit: .kilocalorie(),
            from: start,
            to: end
        )
        async let protein = dailyCumulativeValues(
            .dietaryProtein,
            unit: .gram(),
            from: start,
            to: end
        )
        async let carbohydrates = dailyCumulativeValues(
            .dietaryCarbohydrates,
            unit: .gram(),
            from: start,
            to: end
        )
        async let fat = dailyCumulativeValues(
            .dietaryFatTotal,
            unit: .gram(),
            from: start,
            to: end
        )
        async let weight = dailyWeightValues(from: start, to: end)

        // Ein einzelner nicht lesbarer HealthKit-Typ darf die übrigen Werte
        // nicht ausblenden. Nicht verfügbare Metriken bleiben nil.
        return DailyHealthValues(
            steps: try? await steps,
            distance: try? await distance,
            activeEnergy: try? await activeEnergy,
            basalEnergy: try? await basalEnergy,
            protein: try? await protein,
            carbohydrates: try? await carbohydrates,
            fat: try? await fat,
            weight: try? await weight
        )
    }

    // MARK: - Tagesabfrage

    /// Lädt alle unterstützten Gesundheitswerte für den ausgewählten Kalendertag.
    func metrics(for date: Date) async throws -> HealthMetrics {
        guard !Self.isDisabledForCurrentProcess else {
            return HealthMetrics(
                steps: nil,
                walkingRunningDistanceKilometers: nil,
                activeEnergyKilocalories: nil,
                basalEnergyKilocalories: nil,
                weightKilograms: nil,
                proteinGrams: nil,
                carbohydratesGrams: nil,
                fatGrams: nil
            )
        }

        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else {
            throw HealthKitError.invalidDate
        }

        return await metrics(
            from: start,
            to: end,
            date: date
        )
    }

    private func metrics(from start: Date, to end: Date, date: Date) async -> HealthMetrics {
        async let steps = cumulativeValue(
            .stepCount,
            unit: .count(),
            start: start,
            end: end
        )
        async let distance = cumulativeValue(
            .distanceWalkingRunning,
            unit: .meterUnit(with: .kilo),
            start: start,
            end: end
        )
        async let activeEnergy = cumulativeValue(
            .activeEnergyBurned,
            unit: .kilocalorie(),
            start: start,
            end: end
        )
        async let basalEnergy = cumulativeValue(
            .basalEnergyBurned,
            unit: .kilocalorie(),
            start: start,
            end: end
        )
        async let protein = cumulativeValue(
            .dietaryProtein,
            unit: .gram(),
            start: start,
            end: end
        )
        async let carbohydrates = cumulativeValue(
            .dietaryCarbohydrates,
            unit: .gram(),
            start: start,
            end: end
        )
        async let fat = cumulativeValue(
            .dietaryFatTotal,
            unit: .gram(),
            start: start,
            end: end
        )

        return HealthMetrics(
            steps: try? await steps,
            walkingRunningDistanceKilometers: try? await distance,
            activeEnergyKilocalories: try? await activeEnergy,
            basalEnergyKilocalories: try? await basalEnergy,
            weightKilograms: try? await latestWeight(on: date),
            proteinGrams: try? await protein,
            carbohydratesGrams: try? await carbohydrates,
            fatGrams: try? await fat
        )
    }

    // MARK: - Mengenabfragen

    /// Liefert kumulierte Werte je Kalendertag für einen kompletten Zeitraum.
    private func dailyCumulativeValues(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        from start: Date,
        to end: Date
    ) async throws -> [Date: Double] {
        guard let quantityType = HKObjectType.quantityType(forIdentifier: identifier) else {
            return [:]
        }

        let predicate = HKQuery.predicateForSamples(
            withStart: start,
            end: end,
            options: .strictStartDate
        )
        let anchorDate = Calendar.current.startOfDay(for: start)
        let interval = DateComponents(day: 1)

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsCollectionQuery(
                quantityType: quantityType,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum,
                anchorDate: anchorDate,
                intervalComponents: interval
            )

            query.initialResultsHandler = { _, collection, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }

                var values: [Date: Double] = [:]
                collection?.enumerateStatistics(from: start, to: end) { statistics, _ in
                    if let sum = statistics.sumQuantity()?.doubleValue(for: unit) {
                        values[statistics.startDate] = sum
                    }
                }

                continuation.resume(returning: values)
            }

            self.healthStore.execute(query)
        }
    }

    /// Nimmt pro Tag die zuletzt gespeicherte Gewichtsmessung.
    private func dailyWeightValues(from start: Date, to end: Date) async throws -> [Date: Double] {
        guard let quantityType = HKObjectType.quantityType(forIdentifier: .bodyMass) else {
            return [:]
        }

        let predicate = HKQuery.predicateForSamples(
            withStart: start,
            end: end,
            options: .strictStartDate
        )
        let sortDescriptor = NSSortDescriptor(
            key: HKSampleSortIdentifierEndDate,
            ascending: true
        )

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: quantityType,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [sortDescriptor]
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }

                let calendar = Calendar.current
                var values: [Date: Double] = [:]

                for sample in samples ?? [] {
                    guard let quantitySample = sample as? HKQuantitySample else { continue }
                    let day = calendar.startOfDay(for: quantitySample.endDate)
                    values[day] = quantitySample.quantity.doubleValue(for: .gramUnit(with: .kilo))
                }

                continuation.resume(returning: values)
            }

            self.healthStore.execute(query)
        }
    }

    private func cumulativeValue(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        start: Date,
        end: Date
    ) async throws -> Double? {
        guard let quantityType = HKObjectType.quantityType(forIdentifier: identifier) else {
            return nil
        }

        let predicate = HKQuery.predicateForSamples(
            withStart: start,
            end: end,
            options: .strictStartDate
        )

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsQuery(
                quantityType: quantityType,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum
            ) { _, statistics, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }

                continuation.resume(
                    returning: statistics?.sumQuantity()?.doubleValue(for: unit)
                )
            }

            self.healthStore.execute(query)
        }
    }

    private func latestWeight(on date: Date) async throws -> Double? {
        guard let quantityType = HKObjectType.quantityType(forIdentifier: .bodyMass) else {
            return nil
        }

        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else {
            throw HealthKitError.invalidDate
        }

        let predicate = HKQuery.predicateForSamples(
            withStart: start,
            end: end,
            options: .strictStartDate
        )
        let sortDescriptor = NSSortDescriptor(
            key: HKSampleSortIdentifierEndDate,
            ascending: false
        )

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: quantityType,
                predicate: predicate,
                limit: 1,
                sortDescriptors: [sortDescriptor]
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }

                let weight = (samples?.first as? HKQuantitySample)?.quantity
                    .doubleValue(for: .gram())

                continuation.resume(returning: weight.map { $0 / 1000 })
            }

            self.healthStore.execute(query)
        }
    }
}
