import SwiftUI

/// Titel eines Eingabeblatts mit dem Tag, auf den gebucht wird, sobald er nicht heute ist.
enum BookingDayTitle {
    static func title(_ base: String, for date: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) { return base }
        let day: String
        if calendar.isDateInYesterday(date) {
            day = "Gestern"
        } else if calendar.isDateInTomorrow(date) {
            day = "Morgen"
        } else {
            day = date.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "de_DE")))
        }
        return "\(base) · \(day)"
    }
}

extension EnvironmentValues {
    /// Der im Essen-Tab gewählte Tag. Rezepte buchen „Gegessen“ auf diesen Tag;
    /// ohne Wert (zum Beispiel in Vorschauen) auf heute.
    @Entry var bookingDay: Date?
}

/// Grenze für Buchungen (Wasser, Gewicht, Essen, Gewohnheiten abhaken):
/// höchstens heute, nie in der Zukunft. Es gilt die Uhr des Geräts, auf
/// Reisen also die Zeitzone vor Ort. Fälligkeiten und Pläne (Aufgaben,
/// Pausen, Beginn) sind keine Buchungen und dürfen in der Zukunft liegen.
enum BookingLimit {
    /// Spielraum nach vorn für Zeitpunkte, etwa von der Uhr mit leicht
    /// vorgehender Zeit, damit „jetzt“ nie abgewiesen wird.
    static let tolerance: TimeInterval = 5 * 60

    /// Ob auf diesen Tag gebucht werden darf: heute oder früher.
    static func allows(day: Date, now: Date = .now, calendar: Calendar = .current) -> Bool {
        calendar.startOfDay(for: day) <= calendar.startOfDay(for: now)
    }

    /// Der Tag selbst, oder `now`, wenn er in der Zukunft liegt.
    static func clamped(day: Date, now: Date = .now, calendar: Calendar = .current) -> Date {
        allows(day: day, now: now, calendar: calendar) ? day : now
    }

    /// Der Tag, zu dem Blättern um `days` führt, höchstens heute. nil, wenn es
    /// derselbe Tag bleibt: Dann ändert sich nichts.
    static func day(_ day: Date, movedBy days: Int, now: Date = .now, calendar: Calendar = .current) -> Date? {
        guard let next = calendar.date(byAdding: .day, value: days, to: day) else { return nil }
        let date = clamped(day: next, now: now, calendar: calendar)
        return calendar.isDate(date, inSameDayAs: day) ? nil : date
    }

    /// Zeitpunkt höchstens `now` plus Spielraum; sonst `now`.
    static func clamped(timestamp: Date, now: Date = .now) -> Date {
        timestamp <= now.addingTimeInterval(tolerance) ? timestamp : now
    }
}

/// Zeitpunkt einer Buchung: der gewählte Tag mit der aktuellen Uhrzeit. Ein
/// Tag in der Zukunft wird zu heute (`BookingLimit`).
enum BookingDay {
    static func timestamp(on day: Date, now: Date = .now, calendar: Calendar = .current) -> Date {
        let day = BookingLimit.clamped(day: day, now: now, calendar: calendar)
        return calendar.date(
            bySettingHour: calendar.component(.hour, from: now),
            minute: calendar.component(.minute, from: now),
            second: calendar.component(.second, from: now),
            of: day
        ) ?? day
    }
}
