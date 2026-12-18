import Foundation
import SwiftData

// MARK: - Kennzahl der Health-Automatik

/// Wert aus Apple Health, mit dem sich eine Gewohnheit selbst abhakt. Der
/// Rohwert steht in `Habit.autoMetricRaw` und darf sich nicht ändern.
enum HabitAutoMetric: String, CaseIterable, Identifiable {
    case steps
    case activeEnergy
    case workoutMinutes
    case sleepHours

    var id: Self { self }

    var title: String {
        switch self {
        case .steps: "Schritte"
        case .activeEnergy: "Aktive Energie"
        case .workoutMinutes: "Trainingsminuten"
        case .sleepHours: "Schlaf"
        }
    }

    var symbol: String {
        switch self {
        case .steps: "figure.walk"
        case .activeEnergy: "flame.fill"
        case .workoutMinutes: "figure.run"
        case .sleepHours: "bed.double.fill"
        }
    }

    /// Sinnvoller Startwert beim Einschalten oder Wechseln der Kennzahl.
    var defaultTarget: Double {
        switch self {
        case .steps: 8000
        case .activeEnergy: 500
        case .workoutMinutes: 30
        case .sleepHours: 7.5
        }
    }

    /// Schrittweite im Editor.
    var step: Double {
        switch self {
        case .steps: 500
        case .activeEnergy: 50
        case .workoutMinutes: 5
        case .sleepHours: 0.5
        }
    }

    /// Erlaubte Zielwerte.
    var range: ClosedRange<Double> {
        switch self {
        case .steps: 500 ... 50000
        case .activeEnergy: 50 ... 5000
        case .workoutMinutes: 5 ... 600
        case .sleepHours: 1 ... 14
        }
    }

    /// Zahl ohne Einheit, deutsch formatiert („8.000“, „7,5“).
    func number(_ value: Double) -> String {
        switch self {
        case .sleepHours: VitaFormat.decimal(value, upTo: 1)
        case .steps, .activeEnergy, .workoutMinutes: VitaFormat.number(value.rounded(.down))
        }
    }

    /// Ziel mit Einheit: „8.000 Schritte“, „500 kcal“, „30 Minuten“, „7,5 Stunden“.
    func targetText(_ target: Double) -> String {
        let value = number(target)
        switch self {
        case .steps: return "\(value) Schritte"
        case .activeEnergy: return "\(value) kcal"
        case .workoutMinutes: return "\(value) Minuten"
        case .sleepHours: return "\(value) Stunden"
        }
    }

    /// Fortschritt: „4.200 von 8.000 Schritten“.
    func progressText(value: Double, target: Double) -> String {
        let current = number(value)
        let goal = number(target)
        switch self {
        case .steps: return "\(current) von \(goal) Schritten"
        case .activeEnergy: return "\(current) von \(goal) kcal"
        case .workoutMinutes: return "\(current) von \(goal) Minuten"
        case .sleepHours: return "\(current) von \(goal) Stunden Schlaf"
        }
    }

    /// Hinweis, warum ein Zielwert nicht gespeichert werden kann, sonst nil.
    func validationMessage(for target: Double) -> String? {
        guard target.isFinite, range.contains(target) else {
            return "Ziel zwischen \(targetText(range.lowerBound)) und \(targetText(range.upperBound))."
        }
        return nil
    }
}

// MARK: - Habit

extension Habit {
    /// Gewählte Kennzahl oder nil, wenn die Automatik aus ist.
    var autoMetric: HabitAutoMetric? {
        HabitAutoMetric(rawValue: autoMetricRaw)
    }

    /// Ein Ziel ist eingestellt; nur dann wertet die App Apple Health aus.
    var hasHealthAutomation: Bool {
        autoMetric != nil && autoTarget > 0
    }

    /// Hat Apple Health den Haken an diesem Tag gesetzt?
    func isAutoChecked(on day: Date, calendar: Calendar = .current) -> Bool {
        guard let autoCheckedDay else { return false }
        return calendar.isDate(PlainDay.storedDay(autoCheckedDay, calendar: calendar), inSameDayAs: day)
    }

    /// Hat der Nutzer die Automatik an diesem Tag durch Zurücknehmen angehalten?
    func isAutoPaused(on day: Date, calendar: Calendar = .current) -> Bool {
        guard let autoPausedDay else { return false }
        return calendar.isDate(PlainDay.storedDay(autoPausedDay, calendar: calendar), inSameDayAs: day)
    }

    /// Muss nach jedem Zurücknehmen eines Hakens aufgerufen werden: Heute hakt
    /// die Automatik dann nicht erneut ab. Frühere Tage ändern nichts, weil nur
    /// der heutige Tag automatisch abgehakt wird.
    func noteManualUncheck(on day: Date, now: Date = .now, calendar: Calendar = .current) {
        guard hasHealthAutomation, calendar.isDate(day, inSameDayAs: now) else { return }
        autoPausedDay = calendar.startOfDay(for: now)
        if isAutoChecked(on: now, calendar: calendar) {
            autoCheckedDay = nil
        }
    }
}

// MARK: - Auswertung

/// Entscheidet ohne HealthKit, welche Gewohnheiten heute automatisch abgehakt
/// werden. Nimmt nie einen Haken zurück und ist beliebig oft aufrufbar.
@MainActor
enum HabitAutoCheck {
    /// Soll diese Gewohnheit bei diesem Wert jetzt abgehakt werden?
    static func shouldCheck(
        _ habit: Habit,
        value: Double?,
        completionDays: [Date],
        now: Date,
        calendar: Calendar = .current
    ) -> Bool {
        guard !habit.isArchived, habit.hasHealthAutomation, let value else { return false }
        guard !habit.isAutoPaused(on: now, calendar: calendar) else { return false }
        guard !completionDays.contains(where: { calendar.isDate($0, inSameDayAs: now) }) else { return false }
        guard habit.isDue(on: now, calendar: calendar, completionDays: completionDays) else { return false }
        return value >= habit.autoTarget
    }

    /// Setzt die fälligen Haken im Kontext, ohne zu speichern. Liefert die
    /// abgehakten Gewohnheiten.
    @discardableResult
    static func apply(
        values: [HabitAutoMetric: Double],
        in context: ModelContext,
        now: Date = .now,
        calendar: Calendar = .current
    ) throws -> [Habit] {
        let habits = try context.fetch(FetchDescriptor<Habit>()).filter(\.hasHealthAutomation)
        guard !habits.isEmpty else { return [] }
        let completions = try context.fetch(FetchDescriptor<HabitCompletion>())
        let daysByHabit = Dictionary(grouping: completions, by: \.habitID)
            .mapValues { $0.map { $0.calendarDay(in: calendar) } }

        var checked: [Habit] = []
        for habit in habits {
            guard let metric = habit.autoMetric else { continue }
            let days = daysByHabit[habit.id] ?? []
            guard shouldCheck(habit, value: values[metric], completionDays: days, now: now, calendar: calendar) else {
                continue
            }
            context.insert(HabitCompletion(habitID: habit.id, day: calendar.startOfDay(for: now)))
            habit.autoCheckedDay = calendar.startOfDay(for: now)
            checked.append(habit)
        }
        return checked
    }
}

// MARK: - Schlaf

enum HabitSleep {
    /// Zeitraum, aus dem der Schlaf eines Tages zählt: die Nacht, die an diesem
    /// Morgen endet (18 Uhr am Vortag bis 18 Uhr).
    static func window(for day: Date, calendar: Calendar = .current) -> DateInterval {
        let start = calendar.startOfDay(for: day)
        let from = calendar.date(byAdding: .hour, value: -6, to: start) ?? start
        let to = calendar.date(byAdding: .hour, value: 18, to: start) ?? start
        return DateInterval(start: from, end: max(from, to))
    }

    /// Summe der Schlafphasen in Stunden. Überlappende Einträge (z. B. Uhr und
    /// iPhone) zählen nur einmal; alles außerhalb des Zeitraums fällt weg.
    static func asleepHours(_ intervals: [DateInterval], within window: DateInterval) -> Double {
        let clipped = intervals.compactMap { interval -> DateInterval? in
            let start = max(interval.start, window.start)
            let end = min(interval.end, window.end)
            return end > start ? DateInterval(start: start, end: end) : nil
        }
        .sorted { $0.start < $1.start }

        var total: TimeInterval = 0
        var current: DateInterval?
        for interval in clipped {
            if let open = current, interval.start <= open.end {
                current = DateInterval(start: open.start, end: max(open.end, interval.end))
            } else {
                if let open = current { total += open.duration }
                current = interval
            }
        }
        if let open = current { total += open.duration }
        return total / 3600
    }
}
