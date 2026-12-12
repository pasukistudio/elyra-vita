import Foundation
import OSLog

// MARK: - WeightHealthWriter

/// Schreibt jedes Gewicht der App nach Apple Health und zieht Änderungen
/// und Löschen nach. Fehler (zum Beispiel kein Schreibrecht) stören die App
/// nicht; sie landen im Protokoll.
@MainActor
final class WeightHealthWriter {
    static let shared = WeightHealthWriter(
        store: HealthKitService.isDisabledForCurrentProcess ? nil : HealthBodyMassStore()
    )

    private let store: BodyMassStoring?
    private let logger = Logger(subsystem: "de.pasukistudio.elyra-vita", category: "WeightHealth")

    /// `nil` schaltet das Schreiben ab (Tests, Vorschau).
    init(store: BodyMassStoring?) {
        self.store = store
    }

    /// Legt das Gewicht an oder aktualisiert es. Die Version steigt mit dem
    /// Änderungszeitpunkt, damit Health den alten Wert ersetzt.
    /// `true`, wenn der Wert geschrieben wurde (oder es nichts zu schreiben gibt).
    @discardableResult
    func write(_ entry: WeightEntry) async -> Bool {
        await write(
            id: entry.id,
            kilograms: entry.weightKilograms,
            date: entry.date,
            updatedAt: entry.updatedAt
        )
    }

    @discardableResult
    func write(id: UUID, kilograms: Double, date: Date, updatedAt: Date) async -> Bool {
        guard let store else { return true }
        do {
            try await store.save(
                id: id,
                kilograms: kilograms,
                date: date,
                version: Self.version(for: updatedAt)
            )
            return true
        } catch {
            logger.error("Gewicht nicht nach Health geschrieben: \(error.localizedDescription)")
            return false
        }
    }

    func remove(id: UUID) async {
        guard let store else { return }
        do {
            try await store.delete(id: id)
        } catch {
            logger.error("Gewicht nicht aus Health entfernt: \(error.localizedDescription)")
        }
    }

    /// Fire-and-forget für Stellen ohne `async`.
    func scheduleWrite(_ entry: WeightEntry) {
        let id = entry.id, kg = entry.weightKilograms, date = entry.date, updated = entry.updatedAt
        Task { await write(id: id, kilograms: kg, date: date, updatedAt: updated) }
    }

    func scheduleRemove(id: UUID) {
        Task { await remove(id: id) }
    }

    /// Millisekunden seit 1970: wächst mit jeder Änderung.
    static func version(for date: Date) -> Int {
        max(1, Int(date.timeIntervalSince1970 * 1000))
    }
}
