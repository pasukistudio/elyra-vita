import Foundation
import HealthKit
import OSLog

// MARK: - WaterStoring

/// Wohin Trinkmengen in Apple Health geschrieben werden. Hinter einem
/// Protokoll, damit sich die Regeln ohne Health testen lassen.
nonisolated protocol WaterStoring: Sendable {
    /// Legt die Menge an oder ersetzt den Wert mit derselben ID.
    func save(id: UUID, milliliters: Double, date: Date, version: Int) async throws
    /// Entfernt den Wert mit dieser ID (nur, was diese App geschrieben hat).
    func delete(id: UUID) async throws
}

// MARK: - HealthWaterStore

/// Schreibt Wasser (Dietary Water) nach Apple Health. Die Eintrags-ID steht
/// als Sync-Kennung am Wert, wie beim Gewicht.
nonisolated final class HealthWaterStore: WaterStoring {
    private let healthStore = HKHealthStore()

    private var waterType: HKQuantityType? {
        HKObjectType.quantityType(forIdentifier: .dietaryWater)
    }

    func save(id: UUID, milliliters: Double, date: Date, version: Int) async throws {
        guard HKHealthStore.isHealthDataAvailable(), let type = waterType else { return }
        if healthStore.authorizationStatus(for: type) == .notDetermined {
            try await healthStore.requestAuthorization(toShare: [type], read: [type])
        }
        let sample = HKQuantitySample(
            type: type,
            quantity: HKQuantity(unit: .literUnit(with: .milli), doubleValue: milliliters),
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
        guard HKHealthStore.isHealthDataAvailable(), let type = waterType else { return }
        let predicate = HKQuery.predicateForObjects(
            withMetadataKey: HKMetadataKeySyncIdentifier,
            allowedValues: [id.uuidString]
        )
        let samples: [HKSample] = try await withCheckedThrowingContinuation { continuation in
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
        guard !samples.isEmpty else { return }
        try await healthStore.delete(samples)
    }
}

// MARK: - WaterHealthWriter

/// Schreibt jede Trinkmenge der App nach Apple Health und zieht Änderungen
/// und Löschen nach. Fehler stören die App nicht; sie landen im Protokoll.
@MainActor
final class WaterHealthWriter {
    static let shared = WaterHealthWriter(
        store: HealthKitService.isDisabledForCurrentProcess ? nil : HealthWaterStore()
    )

    private let store: WaterStoring?
    private let logger = Logger(subsystem: "de.pasukistudio.elyra-vita", category: "WaterHealth")

    /// `nil` schaltet das Schreiben ab (Tests, Vorschau).
    init(store: WaterStoring?) {
        self.store = store
    }

    /// `true`, wenn der Wert geschrieben wurde (oder es nichts zu schreiben gibt).
    @discardableResult
    func write(_ entry: WaterEntry) async -> Bool {
        await write(id: entry.id, milliliters: entry.amount, date: entry.date, updatedAt: entry.updatedAt)
    }

    @discardableResult
    func write(id: UUID, milliliters: Int, date: Date, updatedAt: Date) async -> Bool {
        guard let store else { return true }
        do {
            try await store.save(
                id: id,
                milliliters: Double(milliliters),
                date: date,
                version: WeightHealthWriter.version(for: updatedAt)
            )
            return true
        } catch {
            logger.error("Wasser nicht nach Health geschrieben: \(error.localizedDescription)")
            return false
        }
    }

    func remove(id: UUID) async {
        guard let store else { return }
        do {
            try await store.delete(id: id)
        } catch {
            logger.error("Wasser nicht aus Health entfernt: \(error.localizedDescription)")
        }
    }

    /// Fire-and-forget für Stellen ohne `async`.
    func scheduleWrite(_ entry: WaterEntry) {
        let id = entry.id, amount = entry.amount, date = entry.date, updated = entry.updatedAt
        Task { await write(id: id, milliliters: amount, date: date, updatedAt: updated) }
    }

    func scheduleRemove(id: UUID) {
        Task { await remove(id: id) }
    }
}
