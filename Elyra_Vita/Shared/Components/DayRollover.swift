import Foundation

/// Zieht die Tagesauswahl nach, wenn die App über Mitternacht offen war.
enum DayRollover {
    /// Wer beim letzten Mal auf „Heute“ stand, soll weiter auf heute buchen.
    /// Ein bewusst gewählter anderer Tag bleibt stehen.
    static func selectedDate(
        _ selected: Date,
        lastActive: Date,
        now: Date,
        calendar: Calendar = .current
    ) -> Date {
        guard !calendar.isDate(lastActive, inSameDayAs: now),
              calendar.isDate(selected, inSameDayAs: lastActive)
        else {
            return selected
        }
        return now
    }
}
