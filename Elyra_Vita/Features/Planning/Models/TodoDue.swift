import Foundation

// MARK: - TodoDue

/// Kurze Fälligkeit einer Aufgabe für Listenzeilen („Heute“, „Morgen“, „Fr“,
/// „15. Dez.“). Reine Rechnung, damit sie getestet werden kann.
enum TodoDue {
    enum Urgency: Equatable {
        case overdue
        case today
        case upcoming
    }

    struct Label: Equatable {
        let text: String
        let urgency: Urgency
        /// Für VoiceOver ausgeschrieben („Fällig heute“, „Überfällig seit 3. Dezember“).
        let accessibilityText: String
    }

    static func label(for due: Date, now: Date = .now, calendar: Calendar = .current) -> Label {
        let locale = Locale(identifier: "de_DE")
        let today = calendar.startOfDay(for: now)
        let day = calendar.startOfDay(for: due)
        let offset = calendar.dateComponents([.day], from: today, to: day).day ?? 0
        var style = Date.FormatStyle.dateTime.day().month(.abbreviated).locale(locale)
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        var wide = Date.FormatStyle.dateTime.day().month(.wide).locale(locale)
        wide.calendar = calendar
        wide.timeZone = calendar.timeZone
        var weekday = Date.FormatStyle.dateTime.weekday(.abbreviated).locale(locale)
        weekday.calendar = calendar
        weekday.timeZone = calendar.timeZone

        switch offset {
        case ..<(-1):
            return Label(text: due.formatted(style), urgency: .overdue,
                         accessibilityText: "Überfällig seit \(due.formatted(wide))")
        case -1:
            return Label(text: "Gestern", urgency: .overdue, accessibilityText: "Überfällig seit gestern")
        case 0:
            return Label(text: "Heute", urgency: .today, accessibilityText: "Fällig heute")
        case 1:
            return Label(text: "Morgen", urgency: .upcoming, accessibilityText: "Fällig morgen")
        case 2 ... 6:
            let name = due.formatted(weekday).replacingOccurrences(of: ".", with: "")
            return Label(text: name, urgency: .upcoming,
                         accessibilityText: "Fällig am \(due.formatted(.dateTime.weekday(.wide).locale(locale)))")
        default:
            return Label(text: due.formatted(style), urgency: .upcoming,
                         accessibilityText: "Fällig am \(due.formatted(wide))")
        }
    }
}

// MARK: - TodoCompletedPreview

/// Erledigte Aufgaben auf der Planungsseite: standardmäßig eingeklappt, aufgeklappt
/// nur die zuletzt erledigten. Alle stehen weiter in der Liste selbst.
enum TodoCompletedPreview {
    static let limit = 5

    /// Neueste zuerst, höchstens `limit`; eingeklappt keine.
    static func visible(_ tasks: [TodoTask], expanded: Bool, limit: Int = limit) -> [TodoTask] {
        guard expanded else { return [] }
        return Array(
            tasks.filter(\.isCompleted)
                .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
                .prefix(limit)
        )
    }
}
