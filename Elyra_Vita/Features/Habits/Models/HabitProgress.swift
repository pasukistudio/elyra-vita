import Foundation

// MARK: - HabitProgress

/// Reine Rechnungen für die Gewohnheiten-Seite (Tagesfortschritt, Wochen- und
/// Monatsziele). Ohne Oberfläche, damit sie getestet werden können.
enum HabitProgress {
    /// Stand eines Wochen- oder Monatsziels: erledigte Tage im laufenden Zeitraum
    /// und das Ziel (bei teilweiser Pause anteilig kleiner). `nil` für tägliche Gewohnheiten, feste Wochentage und den
    /// festen Tag im Monat, außerdem für einen ganz pausierten Zeitraum ohne Haken.
    struct Period: Equatable {
        let done: Int
        let target: Int
        /// „Woche“ oder „Monat“.
        let unit: String

        /// „1 von 3 diese Woche“.
        var text: String {
            "\(min(done, target)) von \(target) \(unit == "Woche" ? "diese Woche" : "diesen Monat")"
        }
    }

    static func period(
        for habit: Habit,
        on date: Date,
        completionDays: [Date],
        calendar: Calendar = .current
    ) -> Period? {
        let component: Calendar.Component
        switch habit.recurrence {
        case .weekly: component = .weekOfYear
        case .monthly: component = .month
        case .daily, .selectedDays, .monthDay: return nil
        }
        guard let interval = calendar.dateInterval(of: component, for: date) else { return nil }
        let days = Set(
            completionDays
                .filter { $0 >= interval.start && $0 < interval.end }
                .map { calendar.startOfDay(for: $0) }
        )
        let target = habit.periodTarget(on: date, calendar: calendar)
        // Ganz pausiert und nichts abgehakt: kein leerer Balken, „Pausiert“ steht schon da.
        if target == nil, days.isEmpty { return nil }
        return Period(
            done: days.count,
            // Bei teilweiser Pause anteilig kleiner; ganz pausiert (mit Haken) das volle Ziel.
            target: target ?? max(habit.targetCount, 1),
            unit: habit.recurrence == .weekly ? "Woche" : "Monat"
        )
    }

    /// Zusammenfassung für die Karte oben: erledigt, gesamt, längste laufende Serie.
    struct Day: Equatable {
        let done: Int
        let total: Int
        let longestStreak: Int

        var open: Int { max(total - done, 0) }
        var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }
        var allDone: Bool { total > 0 && done >= total }

        /// „Noch 3 offen“, „Alles geschafft“ oder „Heute nichts fällig“.
        var title: String {
            if total == 0 { return "Heute nichts fällig" }
            return allDone ? "Alles geschafft" : "Noch \(open) offen"
        }

        /// „Längste Serie: 12 in Folge“; ohne Serie ein Hinweis. Ohne
        /// Einheit „Tage“, weil Wochen- und Monatsziele in Zeiträumen zählen.
        var subtitle: String {
            longestStreak == 0
                ? "Hake heute ab, um eine Serie zu starten."
                : "Längste Serie: \(longestStreak) in Folge"
        }
    }
}

// MARK: - Symbol

extension HabitProgress {
    /// Symbol der Kachel: das gewählte Symbol, sonst nach Tageszeit der
    /// Erinnerung (morgens Sonnenaufgang, tagsüber Sonne, abends Mond).
    static func symbol(for habit: Habit) -> String {
        if HabitSymbols.isAvailable(habit.symbolName) { return habit.symbolName }
        return symbol(reminderHour: habit.hasReminder ? habit.reminderHour : nil)
    }

    /// `nil` heißt ohne Erinnerung.
    static func symbol(reminderHour: Int?) -> String {
        guard let reminderHour else { return "leaf.fill" }
        switch reminderHour {
        case ..<11: return "sunrise.fill"
        case ..<17: return "sun.max.fill"
        default: return "moon.stars.fill"
        }
    }
}

// MARK: - HabitCompletionIndex

/// Abschlüsse einmal je Darstellung nach Gewohnheit sortiert: Tage für Serien
/// und Ziele, dazu die am Stichtag erledigten Gewohnheiten. Vorher wurde das
/// Verzeichnis für jede Karte neu über alle Abschlüsse gebaut.
struct HabitCompletionIndex {
    private let daysByHabit: [UUID: [Date]]
    private let doneOnDay: Set<UUID>

    init(_ completions: [HabitCompletion], day: Date, calendar: Calendar = .current) {
        var days: [UUID: Set<Date>] = [:]
        var done = Set<UUID>()
        for completion in completions {
            let completionDay = completion.calendarDay(in: calendar)
            days[completion.habitID, default: []].insert(completionDay)
            if calendar.isDate(completionDay, inSameDayAs: day) {
                done.insert(completion.habitID)
            }
        }
        daysByHabit = days.mapValues(Array.init)
        doneOnDay = done
    }

    /// Erledigte Tage (Tagesanfang, ohne Doppel, ohne feste Reihenfolge).
    func days(for habitID: UUID) -> [Date] {
        daysByHabit[habitID] ?? []
    }

    /// Am Stichtag abgehakt?
    func isDone(_ habitID: UUID) -> Bool {
        doneOnDay.contains(habitID)
    }
}
