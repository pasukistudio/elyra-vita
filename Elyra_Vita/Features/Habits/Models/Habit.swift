import Foundation
import SwiftData

enum HabitRecurrence: String, CaseIterable, Identifiable {
    case daily
    case weekly
    case monthly
    case selectedDays
    /// Fester Tag im Monat (`Habit.monthDay`, 0 = letzter Tag).
    case monthDay

    var id: Self {
        self
    }
}

enum HabitTimePreset: String, CaseIterable, Identifiable {
    case morning
    case noon
    case evening
    case custom
    case noReminder

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .morning: return "Morgens"
        case .noon: return "Mittags"
        case .evening: return "Abends"
        case .custom: return "Eigene Uhrzeit"
        case .noReminder: return "Keine Erinnerung"
        }
    }

    var defaultComponents: DateComponents {
        switch self {
        case .morning: return DateComponents(hour: 8, minute: 0)
        case .noon: return DateComponents(hour: 12, minute: 0)
        case .evening: return DateComponents(hour: 20, minute: 0)
        case .custom, .noReminder: return DateComponents(hour: 9, minute: 0)
        }
    }
}

@Model
final class Habit {
    var id: UUID = UUID()
    var name: String = ""
    var note: String = ""
    var recurrenceRawValue: String = HabitRecurrence.daily.rawValue
    var selectedWeekdaysMask: Int = 0
    /// Anzahl der Erledigungen innerhalb einer Woche oder eines Monats.
    var targetCount: Int = 1
    var anchorDate: Date = Date()
    var timePresetRawValue: String = HabitTimePreset.morning.rawValue
    var reminderHour: Int = 8
    var reminderMinute: Int = 0
    var isArchived: Bool = false
    /// Reihenfolge bei gleicher Uhrzeit; per Ziehen in der Planung festgelegt.
    var sortOrder: Int = 0
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    /// Name eines SF Symbols. Leer heißt Symbol nach Tageszeit der Erinnerung.
    /// Seit Schema V2; ändert sich das Modell erneut, die alte Fassung in
    /// `AppSchema` einfrieren und eine neue Version anlegen.
    var symbolName: String = ""
    /// Schlüssel aus `HabitColor` (z. B. "blue"). Leer heißt Grün der Gewohnheiten.
    var colorName: String = ""
    /// Eigene Uhrzeiten je Wochentag bei festen Wochentagen, z. B. "6=13:00"
    /// (Wochentag wie `Calendar`, 1 = Sonntag). Leer heißt: alle gewählten Tage
    /// zur gemeinsamen Uhrzeit. Seit Schema V3.
    var weekdayTimesRaw: String = ""
    /// Tag im Monat für `HabitRecurrence.monthDay`: 1 bis 31, 0 = letzter Tag.
    /// In kürzeren Monaten gilt der letzte Tag. Seit Schema V3.
    var monthDay: Int = 0
    /// Kennzahl aus Apple Health, die die Gewohnheit selbst abhakt (Schlüssel aus
    /// `HabitAutoMetric`). Leer heißt: keine Automatik, alles wie bisher. Seit Schema V4.
    var autoMetricRaw: String = ""
    /// Zielwert der Kennzahl in ihrer Einheit (Schritte, kcal, Minuten, Stunden).
    var autoTarget: Double = 0
    /// Kalendertag, an dem Apple Health den Haken gesetzt hat. So bleibt
    /// nachvollziehbar, welcher Abschluss automatisch kam. Seit Schema V4.
    var autoCheckedDay: Date?
    /// Kalendertag, an dem der Nutzer den Haken selbst zurückgenommen hat. An
    /// diesem Tag hakt die Automatik nicht erneut ab. Seit Schema V4.
    var autoPausedDay: Date?
    /// Pausenzeiträume als Text, z. B. "2026-12-20/2027-01-16;2027-03-01/"
    /// (ganze Tage, Ende einschließlich, leeres Ende = offen). Leer heißt: nie
    /// pausiert. Lesen und Schreiben über `pauses` (Habit+Pause). Seit Schema V6.
    var pausesRaw: String = ""

    init(name: String, recurrence: HabitRecurrence = .daily, anchorDate: Date = .now) {
        let timestamp = Date()
        id = UUID()
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        recurrenceRawValue = recurrence.rawValue
        self.anchorDate = anchorDate
        createdAt = timestamp
        updatedAt = timestamp
    }

    var recurrence: HabitRecurrence {
        get { HabitRecurrence(rawValue: recurrenceRawValue) ?? .daily }
        set { recurrenceRawValue = newValue.rawValue; updatedAt = .now }
    }

    var timePreset: HabitTimePreset {
        get { HabitTimePreset(rawValue: timePresetRawValue) ?? .morning }
        set {
            timePresetRawValue = newValue.rawValue
            let components = newValue.defaultComponents
            reminderHour = components.hour ?? reminderHour
            reminderMinute = components.minute ?? reminderMinute
            updatedAt = .now
        }
    }

    var reminderDateComponents: DateComponents {
        DateComponents(hour: reminderHour, minute: reminderMinute)
    }

    var hasReminder: Bool {
        timePreset != .noReminder
    }

    /// Sortierung nach der Uhrzeit am Tag `date`; Gewohnheiten ohne Erinnerung kommen zuletzt.
    func isBeforeByTime(_ other: Habit, on date: Date = .now, calendar: Calendar = .current) -> Bool {
        let mine = hasReminder ? reminderMinutes(on: date, calendar: calendar) : Int.max
        let theirs = other.hasReminder ? other.reminderMinutes(on: date, calendar: calendar) : Int.max
        if mine != theirs { return mine < theirs }
        if sortOrder != other.sortOrder { return sortOrder < other.sortOrder }
        return name.localizedStandardCompare(other.name) == .orderedAscending
    }

    var reminderTimeText: String {
        guard hasReminder else { return "Keine Erinnerung" }
        return Habit.timeText(minutes: reminderHour * 60 + reminderMinute)
    }

    func update(with configuration: HabitUpdateConfiguration) {
        let before = editedValues
        let trimmedName = configuration.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty {
            name = trimmedName
        }
        note = configuration.note
        recurrenceRawValue = configuration.recurrence.rawValue
        selectedWeekdaysMask = configuration.weekdaysMask
        weekdayTimesRaw = configuration.recurrence == .selectedDays
            ? Habit.encodeWeekdayTimes(
                configuration.weekdayTimes.filter { configuration.weekdaysMask & (1 << ($0.key - 1)) != 0 },
                defaultMinutes: min(max(configuration.hour, 0), 23) * 60 + min(max(configuration.minute, 0), 59)
            )
            : ""
        // Der Editor schlägt immer einen Tag vor; er gilt nur bei dieser Wiederholung.
        if configuration.recurrence == .monthDay {
            monthDay = min(max(configuration.monthDay, 0), 31)
        }
        anchorDate = configuration.anchorDate
        targetCount = min(
            max(configuration.targetCount, 1),
            configuration.recurrence == .monthly ? 31 : 7
        )
        timePresetRawValue = configuration.preset.rawValue
        symbolName = configuration.symbolName
        colorName = configuration.colorName
        reminderHour = min(max(configuration.hour, 0), 23)
        reminderMinute = min(max(configuration.minute, 0), 59)
        updateAutomation(metric: configuration.autoMetric, target: configuration.autoTarget)
        // Nur bei einer echten Änderung: Beim Abgleich gilt die zuletzt geänderte.
        if editedValues != before { updatedAt = .now }
    }

    /// Alles, was `update(with:)` setzt und der Abgleich überträgt.
    private var editedValues: [AnyHashable] {
        [name, note, recurrenceRawValue, selectedWeekdaysMask, weekdayTimesRaw, monthDay, anchorDate, targetCount,
         timePresetRawValue, symbolName, colorName, reminderHour, reminderMinute, autoMetricRaw, autoTarget]
    }

    /// Schaltet die Health-Automatik um. Ein neues Ziel oder eine neue Kennzahl
    /// hebt das Anhalten für heute auf; Abschlüsse bleiben, wie sie sind.
    private func updateAutomation(metric: HabitAutoMetric?, target: Double) {
        guard let metric else {
            autoMetricRaw = ""
            autoTarget = 0
            return
        }
        let clamped = target.isFinite
            ? min(max(target, metric.range.lowerBound), metric.range.upperBound)
            : metric.defaultTarget
        if metric.rawValue != autoMetricRaw || clamped != autoTarget {
            autoPausedDay = nil
        }
        autoMetricRaw = metric.rawValue
        autoTarget = clamped
    }

    /// Ob die Gewohnheit an `date` offen ist. An Pausentagen ist nichts fällig
    /// (nicht auf Heute, keine Erinnerung, keine Automatik); abhaken geht trotzdem.
    func isDue(on date: Date, calendar: Calendar = .current, completionDays: [Date] = []) -> Bool {
        guard !isArchived else { return false }
        // Vor dem Startdatum ist noch nichts fällig.
        guard calendar.startOfDay(for: date) >= calendar.startOfDay(for: anchorDate) else { return false }
        guard !isPaused(on: date, calendar: calendar) else { return false }
        switch recurrence {
        case .daily: return true
        case .weekly, .monthly:
            let component: Calendar.Component = recurrence == .weekly ? .weekOfYear : .month
            guard let interval = calendar.dateInterval(of: component, for: date),
                  let periodEnd = calendar.date(byAdding: component, value: 1, to: interval.start)
            else { return false }
            let completedInPeriod = Set(
                completionDays
                    .filter { $0 >= interval.start && $0 < periodEnd }
                    .map { calendar.startOfDay(for: $0) }
            ).count
            return completedInPeriod < (periodTarget(on: date, calendar: calendar) ?? 0)
        case .selectedDays, .monthDay:
            return isScheduledDay(date, calendar: calendar)
        }
    }

    /// Liefert die aktuelle Serie passend zur Wiederholung des Habits.
    /// Bei Wochen- und Monatszielen zählt eine Serie aus erfüllten Zeiträumen;
    /// bei täglichen bzw. festen Tagen zählt jede geplante Erledigung.
    /// Pausentage zählen weder als erledigt noch als verpasst: Die Serie läuft
    /// nach der Pause mit dem alten Stand weiter. An einem Pausentag dennoch
    /// abgehakt zählt wie sonst.
    func currentStreak(on date: Date = .now, calendar: Calendar = .current, completionDays: [Date] = []) -> Int {
        guard !isArchived else { return 0 }

        let completed = Set(completionDays.map { calendar.startOfDay(for: $0) })
        let today = calendar.startOfDay(for: date)
        let pauseList = pauses(calendar: calendar)
        // Frühester Tag, an dem noch etwas zählen kann; davor endet jede Suche.
        let earliest = (completed.min().map { [$0] } ?? []) + pauseList.map(\.start)
        guard let lowerBound = earliest.min() else { return 0 }
        let isPaused: (Date) -> Bool = { day in pauseList.contains { $0.contains(day, calendar: calendar) } }

        switch recurrence {
        case .daily:
            return dailyStreak(endingAt: today, completed: completed, isPaused: isPaused, lowerBound: lowerBound, calendar: calendar)

        case .selectedDays, .monthDay:
            return selectedDaysStreak(endingAt: today, completed: completed, isPaused: isPaused, lowerBound: lowerBound, calendar: calendar)

        case .weekly, .monthly:
            return periodStreak(endingAt: today, completed: completed, lowerBound: lowerBound, calendar: calendar)
        }
    }

    private func dailyStreak(
        endingAt date: Date,
        completed: Set<Date>,
        isPaused: (Date) -> Bool,
        lowerBound: Date,
        calendar: Calendar
    ) -> Int {
        // Ein heute noch offener Tag bricht die Serie nicht.
        var cursor = date
        if !completed.contains(cursor) {
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { return 0 }
            cursor = previous
        }

        var streak = 0
        while cursor >= lowerBound {
            if completed.contains(cursor) {
                streak += 1
            } else if !isPaused(cursor) {
                break
            }
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return streak
    }

    /// Zählt erledigte Pflichttage in Folge (feste Wochentage oder fester Tag im
    /// Monat). Ein heute noch offener Tag bricht die Serie nicht, ein verpasster
    /// früherer Pflichttag schon; ein pausierter wird übersprungen.
    private func selectedDaysStreak(
        endingAt date: Date,
        completed: Set<Date>,
        isPaused: (Date) -> Bool,
        lowerBound: Date,
        calendar: Calendar
    ) -> Int {
        func isScheduled(_ day: Date) -> Bool {
            isScheduledDay(day, calendar: calendar)
        }

        // Ein Monat hat höchstens 31 Tage; 62 reicht für jeden Abstand zweier Termine.
        let searchDays = recurrence == .monthDay ? 62 : 7
        func previousScheduledDay(before day: Date) -> Date? {
            var cursor = day
            for _ in 0 ..< searchDays {
                guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { return nil }
                cursor = previous
                if isScheduled(cursor) {
                    return cursor
                }
            }
            return nil
        }

        var cursor: Date
        if isScheduled(date), completed.contains(date) {
            cursor = date
        } else if let previous = previousScheduledDay(before: date) {
            cursor = previous
        } else {
            return 0
        }

        var streak = 0
        while cursor >= lowerBound {
            if completed.contains(cursor) {
                streak += 1
            } else if !isPaused(cursor) {
                break
            }
            guard let previous = previousScheduledDay(before: cursor) else { break }
            cursor = previous
        }
        return streak
    }

    /// Zählt erfüllte Wochen oder Monate in Folge. Teilweise pausierte
    /// Zeiträume haben ein anteilig kleineres Ziel (`periodTarget`), ganz
    /// pausierte werden übersprungen, außer das volle Ziel ist trotzdem erreicht.
    private func periodStreak(endingAt date: Date, completed: Set<Date>, lowerBound: Date, calendar: Calendar) -> Int {
        let component: Calendar.Component = recurrence == .weekly ? .weekOfYear : .month

        enum Outcome { case complete, skipped, missed }

        func outcome(_ periodDate: Date) -> Outcome {
            guard let interval = calendar.dateInterval(of: component, for: periodDate),
                  let periodEnd = calendar.date(byAdding: component, value: 1, to: interval.start)
            else {
                return .missed
            }
            let count = completed.filter { $0 >= interval.start && $0 < periodEnd }.count
            guard let target = periodTarget(on: periodDate, calendar: calendar) else {
                return count >= max(targetCount, 1) ? .complete : .skipped
            }
            return count >= target ? .complete : .missed
        }

        func periodEnd(_ periodDate: Date) -> Date {
            calendar.dateInterval(of: component, for: periodDate)?.end ?? periodDate
        }

        // Der laufende Zeitraum bricht die Serie nicht, solange er offen ist.
        var cursor = date
        if outcome(cursor) != .complete {
            guard let previous = calendar.date(byAdding: component, value: -1, to: cursor) else { return 0 }
            cursor = previous
        }

        var streak = 0
        while periodEnd(cursor) > lowerBound {
            switch outcome(cursor) {
            case .complete: streak += 1
            case .skipped: break
            case .missed: return streak
            }
            guard let previous = calendar.date(byAdding: component, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return streak
    }
}

@Model
final class HabitCompletion {
    var id: UUID = UUID()
    var habitID: UUID = UUID()
    var day: Date = Date()
    var completedAt: Date = Date()
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    /// Die ID ist fest: aus Gewohnheit und Kalendertag (`stableID`). So ist
    /// derselbe Abschluss auf jedem Gerät dieselbe Zeile (#27).
    init(habitID: UUID, day: Date, calendar: Calendar = .current) {
        let start = calendar.startOfDay(for: day)
        id = Self.stableID(habitID: habitID, day: start, calendar: calendar)
        self.habitID = habitID
        self.day = start
        completedAt = .now
        createdAt = completedAt
        updatedAt = completedAt
    }

    /// Kalendertag des Abschlusses als Tagesbeginn in `calendar`. `day` ist
    /// Mitternacht der Zeitzone beim Speichern; nach einer Reise bleibt der
    /// Abschluss so auf seinem Tag. Zum Vergleichen immer statt `day` nutzen.
    nonisolated func calendarDay(in calendar: Calendar = .current) -> Date {
        PlainDay.storedDay(day, calendar: calendar)
    }

    /// Gehört der Abschluss zum Kalendertag von `date`?
    nonisolated func isOn(_ date: Date, calendar: Calendar = .current) -> Bool {
        calendar.isDate(calendarDay(in: calendar), inSameDayAs: date)
    }
}

@MainActor
enum HabitCompletionStore {
    /// Die einzige Regel fürs Abhaken (Liste, Heute, Uhr, Mitteilung):
    /// höchstens ein Abschluss je Gewohnheit und Tag. Ein Zurücknehmen löscht alle
    /// Abschlüsse des Tages und merkt es sich, damit die Health-Automatik nicht
    /// gleich wieder abhakt. `completions` dürfen auch andere Gewohnheiten und Tage
    /// enthalten. Speichert nicht; `true`, wenn sich etwas geändert hat.
    /// Abhaken geht höchstens für heute (`BookingLimit`, mit Spielraum für eine
    /// leicht vorgehende Uhr); Zurücknehmen geht immer, auch für alte Einträge
    /// in der Zukunft.
    @discardableResult
    static func setDone(
        _ done: Bool, habit: Habit, day: Date, completions: [HabitCompletion],
        in context: ModelContext, calendar: Calendar = .current, now: Date = .now
    ) -> Bool {
        let matching = completions.filter { $0.habitID == habit.id && $0.isOn(day, calendar: calendar) }
        if done {
            guard matching.isEmpty,
                  BookingLimit.allows(day: day, now: now.addingTimeInterval(BookingLimit.tolerance), calendar: calendar)
            else { return false }
            context.insert(HabitCompletion(habitID: habit.id, day: day, calendar: calendar))
        } else {
            guard !matching.isEmpty else { return false }
            matching.forEach(context.delete)
            habit.noteManualUncheck(on: day, calendar: calendar)
        }
        return true
    }

    /// Alle Abschlüsse einer Gewohnheit, per Abfrage statt über alle.
    static func completions(of habitID: UUID, in context: ModelContext) throws -> [HabitCompletion] {
        try context.fetch(FetchDescriptor<HabitCompletion>(predicate: #Predicate { $0.habitID == habitID }))
    }

    /// Entfernt doppelte Abschlüsse anhand von Habit und Kalendertag und gibt
    /// allen ihre feste ID (`normalize`). Der älteste Datensatz bleibt erhalten,
    /// damit Doppelte nicht mehrfach in Fortschritt und Erinnerungen auftauchen.
    @discardableResult
    static func removeDuplicates(in context: ModelContext, calendar: Calendar = .current) throws -> Bool {
        try !normalize(in: context, calendar: calendar).isEmpty
    }

    /// Bringt jeden Abschluss auf seine feste ID aus Gewohnheit und Kalendertag
    /// (#27). Mehrere Abschlüsse derselben Gewohnheit am selben Tag werden einer:
    /// Es bleibt der früheste (`completedAt`), mit dem frühesten `createdAt`
    /// der Gruppe. Kein Tag geht verloren, nur Doppelte. Wiederholbar: Ein
    /// zweiter Lauf ändert nichts. Speichert nicht.
    static func normalize(in context: ModelContext, calendar: Calendar = .current) throws -> HabitCompletionCleanup {
        let records = try context.fetch(FetchDescriptor<HabitCompletion>())
        var result = HabitCompletionCleanup()
        let groups = Dictionary(grouping: records) { $0.expectedID(in: calendar) }
        for (id, group) in groups {
            let sorted = group.sorted { lhs, rhs in
                if lhs.completedAt != rhs.completedAt { return lhs.completedAt < rhs.completedAt }
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
                return lhs.id.uuidString < rhs.id.uuidString
            }
            guard let kept = sorted.first else { continue }
            for extra in sorted.dropFirst() {
                context.delete(extra)
                result.removed += 1
            }
            if let earliest = group.map(\.createdAt).min(), earliest < kept.createdAt {
                kept.createdAt = earliest
            }
            if kept.id != id {
                kept.id = id
                result.renamed += 1
            }
        }
        return result
    }
}

/// Ergebnis von `HabitCompletionStore.normalize`.
struct HabitCompletionCleanup: Equatable {
    /// Abschlüsse, die ihre feste ID bekommen haben.
    var renamed = 0
    /// Doppelte, die in einem anderen aufgegangen sind.
    var removed = 0

    var isEmpty: Bool { renamed == 0 && removed == 0 }
}
