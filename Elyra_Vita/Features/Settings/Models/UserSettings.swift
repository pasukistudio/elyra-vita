import Foundation
import PasukiUI
import SwiftData

// MARK: - UserSettings

/// Persistierte, geräteübergreifend synchronisierte Benutzereinstellungen.
@Model
final class UserSettings {
    // MARK: - Profil-Daten

    var id: UUID = UUID()
    var name: String = ""

    // MARK: - Erscheinungsbild

    var appearanceRawValue: String =
        PasukiAppearance.system.rawValue

    var accentColorRawValue: String =
        AppAccentColor.blue.rawValue

    /// Frei gewählte Akzentfarbe als Hexwert.
    var customAccentHex: String = "#007AFF"

    // MARK: - Vita-spezifische Tagesziele

    /// Elyra-Vita-spezifisches Wasserziel in Millilitern.
    var waterGoalML: Int = 2500

    /// Persönliches tägliches Kalorienziel.
    var calorieGoal: Int = 1800

    // MARK: - Benachrichtigungen

    // Weitere Benachrichtigungseinstellungen werden später ergänzt.

    // MARK: - Zeitstempel

    /// Zeitpunkt der Profilerstellung.
    var createdAt: Date = Date()

    /// Zeitpunkt der letzten gespeicherten Aenderung.
    var updatedAt: Date = Date()

    // MARK: - Initialisierung

    init(
        name: String = "",
        appearanceRawValue: String =
            PasukiAppearance.system.rawValue,
        accentColorRawValue: String =
            AppAccentColor.blue.rawValue,
        customAccentHex: String = "#007AFF",
        waterGoalML: Int = 2500,
        calorieGoal: Int = 1800
    ) {
        id = UUID()
        self.name = name
        self.appearanceRawValue = appearanceRawValue
        self.accentColorRawValue = accentColorRawValue
        self.customAccentHex = customAccentHex
        self.waterGoalML = min(max(waterGoalML, 500), 6000)
        self.calorieGoal = min(max(calorieGoal, 1000), 6000)
        createdAt = Date()
        updatedAt = Date()
    }

    // MARK: - Änderungen

    /// Markiert die Einstellungen als fachlich geändert.
    func markUpdated() {
        updatedAt = .now
    }
}
