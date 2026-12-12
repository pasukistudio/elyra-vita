import Foundation

struct HabitUpdateConfiguration {
    let name: String
    let note: String
    let recurrence: HabitRecurrence
    let weekdaysMask: Int
    let anchorDate: Date
    let targetCount: Int
    let preset: HabitTimePreset
    let hour: Int
    let minute: Int
    /// Leer heißt Symbol nach Tageszeit.
    var symbolName: String = ""
    /// Leer heißt Grün der Gewohnheiten.
    var colorName: String = ""
    /// Eigene Uhrzeit je Wochentag in Minuten seit Mitternacht (1 = Sonntag).
    /// Nur bei festen Wochentagen; fehlende Tage nutzen `hour`/`minute`.
    var weekdayTimes: [Int: Int] = [:]
    /// Tag im Monat für `.monthDay`, 0 = letzter Tag.
    var monthDay: Int = 0
    /// Kennzahl der Health-Automatik; nil schaltet sie aus.
    var autoMetric: HabitAutoMetric?
    /// Zielwert der Kennzahl; wird in den erlaubten Bereich gelegt.
    var autoTarget: Double = 0
}
