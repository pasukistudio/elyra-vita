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
