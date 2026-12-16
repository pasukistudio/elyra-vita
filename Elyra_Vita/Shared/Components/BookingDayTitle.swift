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

/// Zeitpunkt einer Buchung: der gewählte Tag mit der aktuellen Uhrzeit.
enum BookingDay {
    static func timestamp(on day: Date, now: Date = .now, calendar: Calendar = .current) -> Date {
        calendar.date(
            bySettingHour: calendar.component(.hour, from: now),
            minute: calendar.component(.minute, from: now),
            second: calendar.component(.second, from: now),
            of: day
        ) ?? day
    }
}
