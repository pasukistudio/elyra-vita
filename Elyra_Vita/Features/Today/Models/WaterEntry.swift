import Foundation
import SwiftData

/// Ein einzelner Wassereintrag für einen bestimmten Zeitpunkt.
@Model
final class WaterEntry {
    // MARK: - Trinkereignis

    // Standardwerte direkt am Modell.
    var id: UUID = UUID()
    var date: Date = Date()
    var amount: Int = 0

    // MARK: - Synchronisationsmetadaten

    /// Zeitpunkt der Erstellung des Trinkereignisses.
    var createdAt: Date = Date()

    /// Zeitpunkt der letzten fachlichen Änderung am Eintrag.
    var updatedAt: Date = Date()

    init(id: UUID = UUID(), date: Date = .now, amount: Int) {
        let timestamp = Date()
        self.id = id
        self.date = date
        self.amount = amount
        createdAt = timestamp
        updatedAt = timestamp
    }

    // MARK: - Änderungen

    /// Ändert einen Eintrag und setzt den Konfliktzeitstempel zentral.
    func update(date: Date? = nil, amount: Int? = nil) {
        if let date {
            self.date = date
        }

        if let amount, amount > 0 {
            self.amount = amount
        }

        updatedAt = .now
    }
}
