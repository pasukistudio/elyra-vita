import Foundation
import HealthKit
import OSLog

// MARK: - BodyMassStoring

/// Wohin Körpergewicht in Apple Health geschrieben wird. Hinter einem
/// Protokoll, damit sich die Regeln ohne Health testen lassen.
nonisolated protocol BodyMassStoring: Sendable {
    /// Legt das Gewicht an oder ersetzt den Wert mit derselben ID.
    func save(id: UUID, kilograms: Double, date: Date, version: Int) async throws
    /// Entfernt den Wert mit dieser ID (nur, was diese App geschrieben hat).
    func delete(id: UUID) async throws
}

// MARK: - HealthBodyMassStore

/// Schreibt nach Apple Health. Die Eintrags-ID steht als Sync-Kennung am
/// Wert: derselbe Eintrag mit höherer Version ersetzt den alten Wert, es
/// entsteht nichts doppelt.
nonisolated final class HealthBodyMassStore: BodyMassStoring {
    private let healthStore = HKHealthStore()

    private var bodyMassType: HKQuantityType? {
        HKObjectType.quantityType(forIdentifier: .bodyMass)
    }

    func save(id: UUID, kilograms: Double, date: Date, version: Int) async throws {
        guard HKHealthStore.isHealthDataAvailable(), let type = bodyMassType else { return }
        try await ensureAuthorization(for: type)

        let sample = HKQuantitySample(
            type: type,
            quantity: HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: kilograms),
            start: date,
            end: date,
            metadata: [
                HKMetadataKeySyncIdentifier: id.uuidString,
                HKMetadataKeySyncVersion: version,
                HKMetadataKeyWasUserEntered: true
            ]
        )
        try await healthStore.save(sample)
    }

    func delete(id: UUID) async throws {
        guard HKHealthStore.isHealthDataAvailable(), let type = bodyMassType else { return }
        let samples = try await samples(for: id, type: type)
        guard !samples.isEmpty else { return }
        try await healthStore.delete(samples)
    }

    // MARK: - Hilfen

    /// Fragt nach dem Schreibrecht, falls die Frage noch nie gestellt wurde.
    private func ensureAuthorization(for type: HKQuantityType) async throws {
        if healthStore.authorizationStatus(for: type) == .notDetermined {
            try await healthStore.requestAuthorization(toShare: [type], read: [type])
        }
    }

    private func samples(for id: UUID, type: HKQuantityType) async throws -> [HKSample] {
        let predicate = HKQuery.predicateForObjects(
            withMetadataKey: HKMetadataKeySyncIdentifier,
            allowedValues: [id.uuidString]
        )
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: samples ?? [])
                }
            }
            healthStore.execute(query)
        }
    }
}
