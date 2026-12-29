import Foundation

// MARK: - HabitProgress

/// Reine Rechnungen für die Gewohnheiten-Seite (Woche, Serien, Wochen- und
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

        var isReached: Bool { done >= target }

        /// „1 von 3 Mal geschafft“, „Wochenziel geschafft“ oder darüber hinaus
        /// „2 Mal geschafft, Ziel war 1“; der Zeitraum steht schon in der Überschrift.
        var text: String {
            if done > target { return "\(done) Mal geschafft, Ziel war \(target)" }
            return isReached ? "\(unit)\(unit == "Woche" ? "n" : "s")ziel geschafft" : "\(done) von \(target) Mal geschafft"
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

    /// Heute nichts abzuhaken: freier Tag oder noch vor dem Start. Ein erreichtes
    /// Wochen- oder Monatsziel lässt sich an weiteren Tagen abhaken, in einer
    /// Pause geht es ebenfalls. `days` sind die erledigten Tage.
    static func isResting(_ habit: Habit, on date: Date, days: [Date], calendar: Calendar = .current) -> Bool {
        guard !days.contains(where: { calendar.isDate($0, inSameDayAs: date) }),
              !habit.isPaused(on: date, calendar: calendar) else { return false }
        // Ohne Abschlüsse gefragt: Dann hält das erreichte Ziel nicht auf.
        return !habit.isDue(on: date, calendar: calendar)
    }

    /// Ein Tag der Woche in der Kopfkarte. Es zählen nur Gewohnheiten, die an
    /// diesem Tag dran waren, dazu dennoch abgehakte (`TodayAgenda.progressHabits`).
    struct Day: Equatable, Identifiable {
        let date: Date
        let done: Int
        let total: Int

        var id: Date { date }
        var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }
        var allDone: Bool { total > 0 && done >= total }

        /// „3 von 6 geschafft“, „Alle 6 geschafft“ oder „Heute nichts fällig“.
        var title: String {
            if total == 0 { return "Heute nichts fällig" }
            guard allDone else { return "\(done) von \(total) geschafft" }
            return total == 1 ? "Heute geschafft" : "Alle \(total) geschafft"
        }
    }

    /// Die letzten sieben Tage bis `today`, der heutige zuletzt.
    static func week(
        _ habits: [Habit], index: HabitCompletionIndex, today: Date, calendar: Calendar = .current
    ) -> [Day] {
        let counted = habits.filter { !$0.isArchived && $0.hasFixedDays }
            .map { (habit: $0, days: Set(index.days(for: $0.id))) }
        return (0 ..< 7).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: calendar.startOfDay(for: today)) else { return nil }
            let done = counted.filter { $0.days.contains(date) }.count
            let open = counted.filter { !$0.days.contains(date) && $0.habit.isDue(on: date, calendar: calendar) }.count
            return Day(date: date, done: done, total: done + open)
        }
    }

    /// „24 Tage“, „1 Woche“ oder „3 Mal“: Die Serie zählt je nach Wiederholung
    /// Tage, geplante Termine, Wochen oder Monate.
    static func streakLength(_ count: Int, _ recurrence: HabitRecurrence) -> String {
        switch recurrence {
        case .daily: count == 1 ? "1 Tag" : "\(count) Tage"
        case .selectedDays, .monthDay: "\(count) Mal"
        case .weekly: count == 1 ? "1 Woche" : "\(count) Wochen"
        case .monthly: count == 1 ? "1 Monat" : "\(count) Monate"
        }
    }

    /// „Längste Serie: Lesen, 24 Tage“; ohne laufende Serie nil.
    static func longestStreakText(
        _ habits: [Habit], index: HabitCompletionIndex, today: Date, calendar: Calendar = .current
    ) -> String? {
        let streaks = habits.map {
            (habit: $0, count: $0.currentStreak(on: today, calendar: calendar, completionDays: index.days(for: $0.id)))
        }
        guard let best = streaks.max(by: { $0.count < $1.count }), best.count > 0 else { return nil }
        return "Längste Serie: \(best.habit.name), \(streakLength(best.count, best.habit.recurrence))"
    }
}

// MARK: - HabitDayGroups

/// Die Gruppen der Seite Gewohnheiten; jede Gewohnheit steht genau einmal da.
struct HabitDayGroups {
    /// Heute dran und noch offen, und heute geschafft.
    private(set) var open: [Habit] = []
    private(set) var done: [Habit] = []
    /// Ziele mit freier Wahl des Tages.
    private(set) var week: [Habit] = []
    private(set) var month: [Habit] = []
    /// Feste Tage, die heute nicht an der Reihe sind.
    private(set) var resting: [Habit] = []
    private(set) var paused: [Habit] = []

    /// `habits` in der gewünschten Reihenfolge, `index` für `today`.
    init(_ habits: [Habit], index: HabitCompletionIndex, today: Date, calendar: Calendar = .current) {
        for habit in habits where !habit.isArchived {
            let isDone = index.isDone(habit.id)
            if habit.isPaused(on: today, calendar: calendar), !(isDone && habit.hasFixedDays) {
                paused.append(habit)
            } else if habit.recurrence == .weekly {
                week.append(habit)
            } else if habit.recurrence == .monthly {
                month.append(habit)
            } else if isDone {
                done.append(habit)
            } else if habit.isDue(on: today, calendar: calendar) {
                open.append(habit)
            } else {
                resting.append(habit)
            }
        }
    }
}

// MARK: - HabitStatus

/// Der Text unter dem Namen einer Gewohnheit, getrennt von der Ansicht und
/// damit prüfbar.
struct HabitStatus: Equatable {
    /// „6 Tage in Folge“, „Gestern fehlt, davor 5 Tage“, „1 von 3 Mal geschafft“ …
    let text: String
    /// Uhrzeit der Erinnerung, solange sie heute noch ansteht.
    var time: String?

    init(habit: Habit, days: [Date], missedYesterday: Bool, today: Date, calendar: Calendar = .current) {
        let recurrence = habit.recurrence
        let isDone = days.contains { calendar.isDate($0, inSameDayAs: today) }
        let streak = habit.currentStreak(on: today, calendar: calendar, completionDays: days)
        let length = HabitProgress.streakLength(streak, recurrence)
        let inARow: String? = switch (streak, recurrence) {
        case (0, _): nil
        case (1, .selectedDays), (1, .monthDay): isDone ? "Serie gestartet" : "Zuletzt geschafft"
        default: "\(length) in Folge"
        }

        if let pause = habit.pauseText(on: today, calendar: calendar) {
            // Die Serie ruht, sie geht nicht verloren.
            text = [pause, streak > 0 ? "Serie\u{00A0}\(length.replacing(" ", with: "\u{00A0}"))" : nil].compactMap { $0 }.joined(separator: " · ")
            return
        }
        let period = HabitProgress.period(for: habit, on: today, completionDays: days, calendar: calendar)
        let isOpen = !isDone && habit.isDue(on: today, calendar: calendar, completionDays: days)
        time = isOpen ? habit.reminderTimeOrNil(on: today, calendar: calendar) : nil

        if let period {
            // „1 Woche“ bleibt beim Umbruch zusammen, sonst steht „Ziel war 1 · 1“ da.
            text = [period.text, inARow?.replacing(length, with: length.replacing(" ", with: "\u{00A0}"))]
                .compactMap { $0 }.joined(separator: " · ")
        } else if !isOpen, !isDone {
            // Heute nicht dran: Wichtig ist, wann wieder.
            let plan = recurrence == .selectedDays
                ? habit.weekdayScheduleText
                : [habit.monthDayText, habit.reminderTimeOrNil(on: today, calendar: calendar)]
                    .compactMap { $0 }.joined(separator: " ")
            text = [plan, inARow].compactMap { $0 }.joined(separator: " · ")
        } else {
            let state: String
            if missedYesterday, let yesterday = calendar.date(byAdding: .day, value: -1, to: today) {
                let before = habit.currentStreak(on: yesterday, calendar: calendar, completionDays: days)
                state = before > 0
                    ? "Gestern fehlt, davor \(HabitProgress.streakLength(before, recurrence))"
                    : "Gestern fehlt"
            } else {
                state = inARow ?? (days.isEmpty ? "Heute zum ersten Mal" : "Heute beginnt eine neue Serie")
            }
            let plan: String? = switch recurrence {
            case .selectedDays: Habit.weekdayRangeText(habit.selectedWeekdays, calendar: calendar)
            case .monthDay: habit.monthDayText
            case .daily, .weekly, .monthly: nil
            }
            text = [state, plan].compactMap { $0 }.joined(separator: " · ")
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
