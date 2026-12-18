import Foundation

// MARK: - PlainDay

/// Ein Kalendertag ohne Uhrzeit und Zeitzone, wie die Datenbank ihn als `date`
/// speichert ("2026-12-19"). Umgerechnet wird immer im Kalender des Geräts.
/// Reines Foundation: iPhone und Uhr nutzen dieselbe Datei.
nonisolated enum PlainDay {
    static func string(from date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Beginn des Tages im Kalender des Geräts.
    static func date(from string: String, calendar: Calendar = .current) -> Date? {
        let parts = string.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// Kalendertag eines gespeicherten Tagesbeginns (`startOfDay` beim
    /// Speichern) als Tagesbeginn in `calendar`, auch nach einem Wechsel der
    /// Zeitzone (#45). Liegt der Wert im Kalender auf Mitternacht, gilt dessen
    /// Tag wie bisher. Sonst wurde er in einer anderen Zeitzone gespeichert:
    /// Mitternacht zwischen UTC−11 und UTC+13 plus 13 Stunden fällt immer auf
    /// denselben UTC-Tag, und das ist der Tag beim Speichern.
    static func storedDay(_ stored: Date, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: stored)
        guard start != stored else { return start }
        let original = string(from: stored.addingTimeInterval(13 * 3600), calendar: utc)
        return date(from: original, calendar: calendar) ?? start
    }

    static func isValid(_ string: String) -> Bool {
        guard string.count == 10, let date = date(from: string, calendar: utc) else { return false }
        return self.string(from: date, calendar: utc) == string
    }

    static func adding(_ days: Int, to string: String) -> String? {
        guard let date = date(from: string, calendar: utc),
              let moved = utc.date(byAdding: .day, value: days, to: date) else { return nil }
        return self.string(from: moved, calendar: utc)
    }

    /// Tage von `from` bis `to` (negativ, wenn `to` früher liegt).
    static func days(from: String, to: String) -> Int? {
        guard let start = date(from: from, calendar: utc), let end = date(from: to, calendar: utc) else { return nil }
        return utc.dateComponents([.day], from: start, to: end).day
    }

    /// Wochentag nach ISO: 1 = Montag … 7 = Sonntag.
    static func isoWeekday(of string: String) -> Int? {
        guard let date = date(from: string, calendar: utc) else { return nil }
        let weekday = utc.component(.weekday, from: date) // 1 = Sonntag
        return (weekday + 5) % 7 + 1
    }

    /// Montag der Woche des Tages (Wochen laufen Montag bis Sonntag).
    static func startOfWeek(_ string: String) -> String? {
        guard let weekday = isoWeekday(of: string) else { return nil }
        return adding(1 - weekday, to: string)
    }

    /// Erster Tag des Kalendermonats.
    static func startOfMonth(_ string: String) -> String? {
        guard isValid(string) else { return nil }
        return String(string.prefix(8)) + "01"
    }

    /// Letzter Tag des Kalendermonats.
    static func endOfMonth(_ string: String) -> String? {
        guard let start = startOfMonth(string).flatMap({ date(from: $0, calendar: utc) }),
              let next = utc.date(byAdding: .month, value: 1, to: start),
              let last = utc.date(byAdding: .day, value: -1, to: next) else { return nil }
        return self.string(from: last, calendar: utc)
    }

    /// Rechnen ohne Sommerzeit-Sprünge.
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }()
}
