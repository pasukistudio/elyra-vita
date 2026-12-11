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
}
