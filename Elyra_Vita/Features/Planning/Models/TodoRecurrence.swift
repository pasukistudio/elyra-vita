import Foundation
import Supabase

// MARK: - WeekdayMask

/// Gewählte Wochentage als Bitmaske wie in der Datenbank (`todo_tasks.weekdays`):
/// Bit 0 = Montag … Bit 6 = Sonntag, also 1 = Mo, 2 = Di, 4 = Mi … 64 = So.
nonisolated enum WeekdayMask {
    static let all = 127

    /// Das Bit eines Wochentags (1 = Montag … 7 = Sonntag); 0 für ungültige Tage.
    static func bit(_ weekday: Int) -> Int {
        (1 ... 7).contains(weekday) ? 1 << (weekday - 1) : 0
    }

    static func contains(_ mask: Int, _ weekday: Int) -> Bool {
        mask & bit(weekday) != 0
    }

    /// Die gewählten Tage in Wochenreihenfolge (Montag zuerst).
    static func days(_ mask: Int) -> [Int] {
        (1 ... 7).filter { contains(mask, $0) }
    }

    /// Erster gewählter Tag ab Montag; so steht er in `weekday` für ältere App-Stände.
    static func first(_ mask: Int) -> Int? {
        days(mask).first
    }

    static func isValid(_ mask: Int) -> Bool {
        (1 ... all).contains(mask)
    }

    static func of(_ days: some Sequence<Int>) -> Int {
        days.reduce(0) { $0 | bit($1) }
    }

    /// Ob der Wochentag des reinen Datums gewählt ist.
    static func contains(_ mask: Int, day: String) -> Bool {
        PlainDay.isoWeekday(of: day).map { contains(mask, $0) } ?? false
    }

    /// Der erste gewählte Tag ab `day` (einschließlich).
    static func next(onOrAfter day: String, in mask: Int) -> String? {
        guard isValid(mask) else { return nil }
        for offset in 0 ..< 7 {
            if let candidate = PlainDay.adding(offset, to: day), contains(mask, day: candidate) { return candidate }
        }
        return nil
    }
}

// MARK: - TodoRecurrence

/// Wie sich eine Aufgabe im Haushalt wiederholt.
nonisolated enum TodoRecurrence: String, CaseIterable, Identifiable {
    /// Gewöhnliche Aufgabe ohne Punkte (in Punkte-Listen früher „Einmalig“).
    case none
    /// An festen Wochentagen („jeden Samstag Wäsche“, „Mo, Do und Sa“).
    case weekly
    /// Alle N Tage, gezählt ab dem letzten Erledigen.
    case interval
    /// x-mal pro Woche (Montag bis Sonntag), egal an welchem Tag.
    case perWeek = "per_week"
    /// x-mal pro Kalendermonat, egal an welchem Tag.
    case perMonth = "per_month"
    /// Bei Bedarf: ohne Fälligkeit, abhaken, wann immer es anfällt
    /// (Waschmaschine, Spülmaschine), auch mehrmals am Tag.
    case onDemand = "on_demand"
    /// Einmalig mit Punkten (Schreibtisch aufbauen): optional mit Datum,
    /// abgehakt genau einmal, danach erledigt.
    case once

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "Einmalig"
        case .weekly: "Wochentag"
        case .interval: "Alle N Tage"
        case .perWeek: "Pro Woche"
        case .perMonth: "Pro Monat"
        case .onDemand: "Bei Bedarf"
        case .once: "Einmalig"
        }
    }

    /// Eine Anzahl je Zeitraum statt fester Tage.
    var isCount: Bool {
        self == .perWeek || self == .perMonth
    }

    /// Höchste Anzahl, wie die Datenbank sie erlaubt: einmal am Tag, im Monat
    /// höchstens 28-mal, damit es auch im Februar zu schaffen ist.
    var maxTimes: Int {
        switch self {
        case .perWeek: 7
        case .perMonth: 28
        default: 1
        }
    }

    /// `todo_tasks.cooldown_minutes` in der Datenbank (dort fest 30). Eine Sperre
    /// zwischen zwei Haken gibt es nicht; der Wert kennzeichnet nur noch App-Stände,
    /// die die Art kennen.
    static let cooldownMinutes = 30

    /// „diese Woche“ oder „diesen Monat“.
    var currentPeriod: String {
        self == .perMonth ? "diesen Monat" : "diese Woche"
    }
}

// MARK: - Zeitraum

/// Der Zeitraum einer Aufgabe mit Anzahl, wie `private.count_period` in der
/// Datenbank: Woche Montag bis Sonntag oder Kalendermonat.
nonisolated enum ChorePeriod {
    static func start(of day: String, recurrence: TodoRecurrence) -> String? {
        switch recurrence {
        case .perWeek: PlainDay.startOfWeek(day)
        case .perMonth: PlainDay.startOfMonth(day)
        default: nil
        }
    }

    static func end(of day: String, recurrence: TodoRecurrence) -> String? {
        switch recurrence {
        case .perWeek: PlainDay.startOfWeek(day).flatMap { PlainDay.adding(6, to: $0) }
        case .perMonth: PlainDay.endOfMonth(day)
        default: nil
        }
    }
}

/// Stand einer Aufgabe „x-mal pro Woche/Monat“ an einem Tag.
nonisolated struct ChoreCount: Equatable {
    let recurrence: TodoRecurrence
    let times: Int
    /// Haken im laufenden Zeitraum (auch von vor einer Änderung des Plans).
    let done: Int
    /// Heute gibt es schon einen Haken: erst morgen wieder.
    let doneToday: Bool
    let today: String
    let periodStart: String
    let periodEnd: String
    /// Beginn des Plans (`nextDue`); davor zählt kein Haken.
    let planStart: String

    /// `days` sind die Tage der Erledigungen dieser Aufgabe (`doneOn` und
    /// `dueOn`; bei Wochentagen kann eine Runde früher erledigt sein).
    init?(recurrence: TodoRecurrence, times: Int, planStart: String?, doneOn: [String], dueOn: [String], today: String) {
        guard recurrence.isCount,
              let start = ChorePeriod.start(of: today, recurrence: recurrence),
              let end = ChorePeriod.end(of: today, recurrence: recurrence) else { return nil }
        self.recurrence = recurrence
        self.times = min(max(times, 1), recurrence.maxTimes)
        done = doneOn.filter { $0 >= start && $0 <= end }.count
        doneToday = doneOn.contains(today) || dueOn.contains(today)
        self.today = today
        periodStart = start
        periodEnd = end
        self.planStart = planStart ?? start
    }

    var remaining: Int { max(times - done, 0) }

    /// Die Anzahl ist erreicht: erledigt bis zum nächsten Zeitraum.
    var isComplete: Bool { done >= times }

    /// Tage bis zum Ende des Zeitraums, heute eingeschlossen.
    var daysLeft: Int {
        (PlainDay.days(from: today, to: periodEnd) ?? 0) + 1
    }

    /// Knapp: Es bleiben nicht mehr Tage als offene Haken. Dann gehört die
    /// Aufgabe zu „Heute dran“ (außer heute ist schon abgehakt).
    var isTight: Bool {
        !isComplete && !doneToday && daysLeft <= remaining
    }

    /// Ab diesem Tag ist es knapp, wenn bis dahin nichts mehr abgehakt wird.
    var tightFrom: String {
        PlainDay.adding(1 - remaining, to: periodEnd) ?? periodEnd
    }

    var canCompleteToday: Bool {
        !isComplete && !doneToday && today >= planStart
    }

    /// „1 von 2 diese Woche“, „0 von 1 diesen Monat“.
    var text: String {
        "\(min(done, times)) von \(times) \(recurrence.currentPeriod)"
    }
}

extension TodoTask {
    var recurrence: TodoRecurrence {
        get { TodoRecurrence(rawValue: recurrenceRawValue) ?? .none }
        set { recurrenceRawValue = newValue.rawValue }
    }

    /// Wiederholt sich (alles außer gewöhnlich und einmalig).
    var isRecurring: Bool { recurrence != .none && recurrence != .once }

    /// Hat einen Plan mit Punkten: wiederkehrend oder einmalig.
    var hasPointsPlan: Bool { recurrence != .none }

    /// Einmalig mit Punkten ist erledigt: laut Server (`is_completed`) oder
    /// weil der Haken schon hier ist und der Abgleich noch fehlt. Bei anderen
    /// Arten immer false.
    func isOnceDone(completions: [TaskCompletion]) -> Bool {
        guard recurrence == .once else { return false }
        return isCompleted || completions.contains { $0.taskID == id && !$0.isSkipped && $0.dueOn == nextDue }
    }

    /// Der Tag, an dem eine einmalige Aufgabe dran ist ("2026-12-19"); nil ohne Datum.
    func onceDay(calendar: Calendar = .current) -> String? {
        guard recurrence == .once, let dueDate else { return nil }
        return PlainDay.string(from: dueDate, calendar: calendar)
    }

    /// Fälligkeit, wie die Zeile mit Punkten sie zeigt: bei „einmalig“ das
    /// Datum der Aufgabe, bei „bei Bedarf“ keine, sonst die nächste Runde.
    var choreDueDate: Date? {
        switch recurrence {
        case .once: dueDate.map { Calendar.current.startOfDay(for: $0) }
        case .onDemand: nil
        default: nextDueDate
        }
    }

    /// Wie oft im Zeitraum bei „x-mal pro Woche/Monat“ (mindestens 1), sonst 0.
    var times: Int {
        guard recurrence.isCount else { return 0 }
        return min(max(timesPerPeriod, 1), recurrence.maxTimes)
    }

    /// Stand im laufenden Zeitraum bei „x-mal pro Woche/Monat“, sonst nil.
    func count(completions: [TaskCompletion], today: String) -> ChoreCount? {
        guard recurrence.isCount else { return nil }
        let mine = completions.filter { $0.taskID == id && !$0.isSkipped }
        return ChoreCount(
            recurrence: recurrence, times: times, planStart: nextDue,
            doneOn: mine.map(\.doneOn), dueOn: mine.map(\.dueOn), today: today
        )
    }

    /// Die gewählten Wochentage bei "weekly" als Bitmaske; ohne eigene Auswahl
    /// (Stand vor den mehreren Tagen) der eine `weekday`. Sonst 0.
    var weekdays: Int {
        guard recurrence == .weekly else { return 0 }
        if WeekdayMask.isValid(weekdaysMask) { return weekdaysMask }
        return weekday.map(WeekdayMask.bit) ?? 0
    }

    /// Eine Aufgabe mit Punkten: wiederkehrend oder einmalig in einer Liste,
    /// die Punkte zählt. Sie wird über den Server abgehakt; wiederkehrende
    /// bleiben immer offen.
    func isChore(in list: TodoList?) -> Bool {
        hasPointsPlan && list?.countsPoints == true
    }

    /// Fälligkeit als Datum (Beginn des Tages auf diesem Gerät).
    var nextDueDate: Date? {
        nextDue.flatMap { PlainDay.date(from: $0) }
    }

    /// Setzt den Wiederholungsplan mit einem Wochentag (wie vor den mehreren Tagen).
    func updateSchedule(
        recurrence: TodoRecurrence, weekday: Int?, intervalDays: Int, points: Int, reminderMinutes: Int?,
        today: String
    ) {
        updateSchedule(
            recurrence: recurrence, weekdays: WeekdayMask.bit(min(max(weekday ?? 1, 1), 7)),
            intervalDays: intervalDays, points: points, reminderMinutes: reminderMinutes, today: today
        )
    }

    /// Setzt den Wiederholungsplan. Ändert er sich, beginnt die Fälligkeit neu
    /// ab `today`; sonst bleibt sie, wie der Server sie führt. `weekdays` ist die
    /// Bitmaske der Tage bei "weekly" (mindestens einer; leer heißt Montag),
    /// `times` die Anzahl bei „x-mal pro Woche/Monat“. Eine andere Anzahl ist
    /// kein neuer Plan: Was im Zeitraum abgehakt ist, zählt weiter.
    func updateSchedule(
        recurrence: TodoRecurrence, weekdays: Int, intervalDays: Int, times: Int = 1, points: Int,
        reminderMinutes: Int?, today: String
    ) {
        let mask = recurrence == .weekly ? (WeekdayMask.isValid(weekdays) ? weekdays : WeekdayMask.bit(1)) : 0
        let interval = min(max(intervalDays, 1), 365)
        let changed = recurrence != self.recurrence
            || (recurrence == .weekly && mask != self.weekdays)
            || (recurrence == .interval && interval != self.intervalDays)
            || (recurrence != .none && nextDue == nil)
        self.recurrence = recurrence
        // Der erste gewählte Tag, wie ihn die Datenbank für ältere App-Stände führt.
        weekday = recurrence == .weekly ? WeekdayMask.first(mask) : nil
        weekdaysMask = mask
        timesPerPeriod = recurrence.isCount ? min(max(times, 1), recurrence.maxTimes) : 0
        // Bei "weekly" bleibt der Abstand stehen; die Datenbank verlangt nur 1…365.
        if recurrence == .interval { self.intervalDays = interval }
        self.points = min(max(points, 1), 5)
        // „Bei Bedarf“ ist nie fällig und erinnert deshalb nie; „einmalig“ nur mit Datum.
        let remindsAtAll = recurrence != .onDemand && (recurrence != .once || dueDate != nil)
        self.reminderMinutes = remindsAtAll ? reminderMinutes.map { min(max($0, 0), 1439) } : nil
        if recurrence == .none {
            nextDue = nil
        } else if recurrence == .once {
            // Einmalig: Datum und „erledigt“ führt die Aufgabe selbst. Erledigt
            // setzt nur der Server; ein neuer Plan beginnt offen.
            if changed {
                nextDue = TodoRecurrenceRules.firstDue(recurrence: recurrence, weekdays: mask, today: today)
                isCompleted = false
                completedAt = nil
            }
        } else {
            if changed {
                nextDue = TodoRecurrenceRules.firstDue(recurrence: recurrence, weekdays: mask, today: today)
            }
            // Wiederkehrende Aufgaben sind nie „erledigt“ und haben kein eigenes Datum.
            isCompleted = false
            completedAt = nil
            dueDate = nil
        }
        updatedAt = .now
    }
}

// MARK: - Regeln

/// Die Regeln der Datenbank für wiederkehrende Aufgaben, hier nachgebaut: Was
/// die App vorab prüft, lehnt der Server sonst ab.
nonisolated enum TodoRecurrenceRules {
    /// Wie lange ein eigener Haken zurückgenommen werden kann.
    static let undoWindow: TimeInterval = 48 * 60 * 60

    /// Erste Fälligkeit eines neuen Plans: der nächste gewählte Wochentag (auch
    /// heute), bei „alle N Tage“ heute, bei einer Anzahl der Beginn des
    /// laufenden Zeitraums (so zählt die ganze Woche oder der ganze Monat).
    /// Bei „bei Bedarf“ der Tag, an dem der Plan beginnt; fällig wird nichts.
    static func firstDue(recurrence: TodoRecurrence, weekdays: Int, today: String) -> String? {
        switch recurrence {
        case .none: return nil
        case .interval, .onDemand, .once: return today
        case .weekly: return WeekdayMask.next(onOrAfter: today, in: weekdays)
        case .perWeek, .perMonth: return ChorePeriod.start(of: today, recurrence: recurrence)
        }
    }

    static func firstDue(recurrence: TodoRecurrence, weekday: Int?, today: String) -> String? {
        firstDue(recurrence: recurrence, weekdays: weekday.map(WeekdayMask.bit) ?? 0, today: today)
    }

    /// Ab diesem Tag lässt der Server das Abhaken zu: einen Tag früher, außer
    /// bei Aufgaben im Abstand von ein oder zwei Tagen und wenn der Tag davor
    /// selbst ein gewählter Wochentag ist (Mo und Di: Die Runde vom Dienstag
    /// gehört nicht auf den Montag). Wer heute schon abgehakt hat
    /// (`lastDoneOn`), kann erst morgen wieder: ein Haken je Tag.
    static func earliestDay(
        recurrence: TodoRecurrence, intervalDays: Int, weekdays: Int, nextDue: String, lastDoneOn: String? = nil
    ) -> String? {
        guard let dayBefore = PlainDay.adding(-1, to: nextDue) else { return nil }
        let early = switch recurrence {
        case .interval: intervalDays < 3 ? 0 : 1
        case .weekly: WeekdayMask.contains(weekdays, day: dayBefore) ? 0 : 1
        case .none, .perWeek, .perMonth, .onDemand, .once: 0
        }
        guard let earliest = PlainDay.adding(-early, to: nextDue) else { return nil }
        guard let lastDoneOn, let dayAfter = PlainDay.adding(1, to: lastDoneOn) else { return earliest }
        return max(earliest, dayAfter)
    }

    static func canComplete(
        recurrence: TodoRecurrence, intervalDays: Int, weekdays: Int, nextDue: String?, today: String,
        lastDoneOn: String? = nil
    ) -> Bool {
        guard recurrence != .none, let nextDue else { return false }
        // Einmalig: jederzeit, solange nicht erledigt (das prüft der Aufrufer).
        if recurrence == .once { return true }
        guard let earliest = earliestDay(
            recurrence: recurrence, intervalDays: intervalDays, weekdays: weekdays, nextDue: nextDue,
            lastDoneOn: lastDoneOn
        ) else {
            return false
        }
        return today >= earliest
    }

    /// „Bei Bedarf“ ist nie überfällig; das prüft die Zeile (`ChoreRowState`).
    static func isOverdue(nextDue: String?, today: String) -> Bool {
        guard let nextDue else { return false }
        return nextDue < today
    }

    /// Die nächste Fälligkeit nach einer Erledigung, wie `complete_task` sie setzt:
    /// bei Wochentagen der nächste gewählte Tag nach dem Erledigen (oder nach
    /// der Fälligkeit, wenn früher erledigt).
    static func following(recurrence: TodoRecurrence, intervalDays: Int, weekdays: Int, nextDue: String, doneOn: String) -> String? {
        switch recurrence {
        case .none: return nil
        // Abhaken ändert den Plan nicht.
        case .perWeek, .perMonth, .onDemand, .once: return nextDue
        case .interval: return PlainDay.adding(intervalDays, to: doneOn)
        case .weekly:
            guard let dayAfter = PlainDay.adding(1, to: max(doneOn, nextDue)) else { return nil }
            return WeekdayMask.next(onOrAfter: dayAfter, in: weekdays)
        }
    }

    /// Ob sich die Runde `nextDue` auslassen lässt, wie `skip_task` prüft: nur
    /// bei Wochentagen und „alle N Tage“, nur wenn sie heute fällig oder
    /// überfällig ist.
    static func canSkip(recurrence: TodoRecurrence, nextDue: String?, today: String) -> Bool {
        guard recurrence == .weekly || recurrence == .interval, let nextDue else { return false }
        return nextDue <= today
    }

    /// Die nächste Fälligkeit nach dem Auslassen, wie `skip_task` sie setzt:
    /// der nächste Plantag nach der ausgelassenen Runde, aber nicht vor heute.
    /// Gestern ausgelassen und heute ist ein Plantag: heute. Heute ausgelassen:
    /// der nächste Plantag danach. Plantage bei „alle N Tage“ sind die
    /// Fälligkeit plus ein Vielfaches von N.
    static func afterSkip(
        recurrence: TodoRecurrence, intervalDays: Int, weekdays: Int, nextDue: String, today: String
    ) -> String? {
        switch recurrence {
        case .interval:
            let interval = max(intervalDays, 1)
            guard let late = PlainDay.days(from: nextDue, to: today) else { return nil }
            let steps = max(1, (late + interval - 1) / interval)
            return PlainDay.adding(steps * interval, to: nextDue)
        case .weekly:
            guard let dayAfter = PlainDay.adding(1, to: nextDue) else { return nil }
            return WeekdayMask.next(onOrAfter: max(dayAfter, today), in: weekdays)
        case .none, .perWeek, .perMonth, .onDemand, .once:
            return nil
        }
    }

    /// Die nächsten Runden ab `nextDue` bis einschließlich `through`: bei
    /// Wochentagen jeder gewählte Tag, sonst nur die Fälligkeit selbst.
    static func upcomingDays(recurrence: TodoRecurrence, weekdays: Int, nextDue: String, through: String) -> [String] {
        guard recurrence == .weekly, WeekdayMask.isValid(weekdays) else { return [nextDue] }
        var days = [nextDue]
        var day = nextDue
        while let next = PlainDay.adding(1, to: day), next <= through {
            if WeekdayMask.contains(weekdays, day: next) { days.append(next) }
            day = next
        }
        return days
    }

    /// Eigene Haken gehen 48 Stunden lang zurückzunehmen.
    static func canUndo(userID: UUID?, createdAt: Date, me: UUID?, now: Date = .now) -> Bool {
        guard let me, userID == me else { return false }
        return now.timeIntervalSince(createdAt) < undoWindow
    }

    /// Wie die Prüfungen in der Datenbank. Eine Zeile, die sie verletzt, würde
    /// den ganzen Abgleich anhalten; sie bleibt deshalb auf dem Gerät.
    static func isValidTaskRow(_ row: SyncRow) -> Bool {
        // Ein Server ohne Haushaltspunkte bekommt die Spalten gar nicht.
        guard row["recurrence"] != nil else { return true }
        guard let recurrence = row.string("recurrence").flatMap(TodoRecurrence.init(rawValue:)) else { return false }
        guard let interval = row.int("interval_days"), (1 ... 365).contains(interval) else { return false }
        guard let points = row.int("points"), (1 ... 5).contains(points) else { return false }
        let weekday = row.int("weekday")
        if row["weekday"] != .null, !(1 ... 7).contains(weekday ?? 0) { return false }
        // Anzahl je Zeitraum: Nur ein Server, der sie kennt, bekommt die Spalte
        // und die beiden Arten. Dort gibt es keinen Wochentag.
        if recurrence.isCount {
            guard let times = row.int("times_per_period"), (1 ... recurrence.maxTimes).contains(times),
                  row["weekday"] == .null, row["weekdays"] == nil || row["weekdays"] == .null else { return false }
        } else if let entry = row["times_per_period"], entry != .null {
            return false
        }
        // Bei Bedarf: Nur ein Server, der die Art kennt, bekommt den Abstand.
        // Dort gibt es weder Wochentag noch Anzahl noch Erinnerung.
        if recurrence == .onDemand {
            guard row.int("cooldown_minutes") == TodoRecurrence.cooldownMinutes, row["weekday"] == .null,
                  row["weekdays"] == nil || row["weekdays"] == .null,
                  row["times_per_period"] == nil || row["times_per_period"] == .null,
                  row["reminder_minutes"] == .null else { return false }
        } else if let entry = row["cooldown_minutes"], entry != .null {
            return false
        }
        // Einmalig: Nur ein Server, der die Art kennt, bekommt das Kennzeichen.
        // Dort gibt es keinen Wochentag.
        if recurrence == .once {
            guard row.bool("once") == true, row["weekday"] == .null,
                  row["weekdays"] == nil || row["weekdays"] == .null else { return false }
        } else if let entry = row["once"], entry != .null {
            return false
        }
        // Nur mit Server, der mehrere Tage kennt: weekday ist der erste gewählte Tag.
        if let entry = row["weekdays"], entry != .null {
            guard let mask = row.int("weekdays"), WeekdayMask.isValid(mask), WeekdayMask.first(mask) == weekday else {
                return false
            }
        }
        if row["reminder_minutes"] != .null, !(0 ... 1439).contains(row.int("reminder_minutes") ?? -1) { return false }
        let nextDue = row.string("next_due")
        if row["next_due"] != .null, !(nextDue.map(PlainDay.isValid) ?? false) { return false }
        if recurrence != .none {
            guard nextDue != nil else { return false }
            if recurrence == .weekly, weekday == nil { return false }
        }
        return true
    }
}

// MARK: - Meldungen

/// Meldungen der Datenbank auf Deutsch.
nonisolated enum ChoreMessages {
    static func text(for error: Error) -> String {
        if error is URLError {
            return "Keine Verbindung. Zum Abhaken mit Punkten brauchst du Internet."
        }
        return text(forServerMessage: error.localizedDescription)
    }

    static func text(forServerMessage message: String) -> String {
        let known: [(String, String)] = [
            ("already done", "Das ist für diese Runde schon erledigt."),
            ("schedule changed", "Die Aufgabe wurde inzwischen geändert. Schau bitte noch einmal drauf."),
            ("not due yet", "Das ist noch nicht fällig."),
            ("date out of range", "Das Datum passt nicht. Stimmen Datum und Uhrzeit auf deinem iPhone?"),
            ("task does not count points", "Diese Aufgabe zählt keine Punkte."),
            ("task not found", "Die Aufgabe gibt es nicht mehr."),
            ("task cannot be skipped", "Diese Aufgabe lässt sich nicht auslassen."),
            ("too late to undo", "Nach 48 Stunden lässt sich ein Haken nicht mehr zurücknehmen."),
            ("completion not found", "Diesen Haken kannst du nicht zurücknehmen."),
            ("completion was undone", "Dieser Haken wurde schon zurückgenommen."),
            ("completion id already used", "Das hat nicht geklappt. Versuch es bitte noch einmal."),
            ("account required", "Dafür brauchst du ein Konto."),
            ("permission denied", "Dafür brauchst du ein Konto im Haushalt."),
            ("missing argument", "Das hat nicht geklappt. Versuch es bitte noch einmal."),
        ]
        if let match = known.first(where: { message.contains($0.0) }) { return match.1 }
        if message.localizedCaseInsensitiveContains("offline") || message.localizedCaseInsensitiveContains("network") {
            return "Keine Verbindung. Zum Abhaken mit Punkten brauchst du Internet."
        }
        return "Das hat nicht geklappt: \(message)"
    }

    /// Fehler, nach denen der lokale Stand veraltet ist und neu geladen werden sollte.
    static func needsRefresh(_ error: Error) -> Bool {
        let message = error.localizedDescription
        return ["already done", "schedule changed", "task not found", "task does not count points",
                "completion was undone", "not due yet", "task cannot be skipped"].contains { message.contains($0) }
    }

    static func isOffline(_ error: Error) -> Bool {
        error is URLError
    }
}

// MARK: - Heute und später

/// Ein Haken von heute mit seiner Aufgabe.
struct ChoreTick: Identifiable {
    let task: TodoTask
    let completion: TaskCompletion

    var id: UUID { completion.id }
}

/// Erledigungen nach Aufgabe gruppiert, einmal je Darstellung gebildet. Die
/// Reihenfolge innerhalb einer Aufgabe bleibt wie in der Eingabe.
struct TaskCompletionIndex {
    private let byTask: [UUID: [TaskCompletion]]

    init(_ completions: [TaskCompletion]) {
        byTask = Dictionary(grouping: completions, by: \.taskID)
    }

    /// Alle Erledigungen (auch ausgelassene) der Aufgabe.
    subscript(taskID: UUID) -> [TaskCompletion] {
        byTask[taskID] ?? []
    }
}

/// Offene Aufgaben einer Punkte-Liste, getrennt nach dem, was heute dran ist.
/// Reihenfolge der Trennungen: Heute dran, Diese Woche, Diesen Monat,
/// Einmalig, Bei Bedarf, Später, Ohne Punkte. Aufgaben mit Anzahl lassen sich an jedem Tag
/// abhaken und stehen deshalb vor den kommenden Runden.
struct ChoreDayGroups {
    /// Fällige und überfällige Aufgaben mit Punkten, dazu Aufgaben mit Anzahl,
    /// bei denen es knapp wird.
    var due: [TodoTask] = []
    /// x-mal pro Woche, noch nicht knapp; erreichte zuletzt.
    var thisWeek: [TodoTask] = []
    /// x-mal pro Monat, noch nicht knapp; erreichte zuletzt.
    var thisMonth: [TodoTask] = []
    /// Einmalig ohne Datum, noch offen: nie fällig, zählt nicht bei „offen“.
    /// Mit Datum stehen sie ab dem Tag unter „Heute dran“, vorher unter „Später“.
    var once: [TodoTask] = []
    /// Bei Bedarf: immer da, nie fällig, zählt nicht bei „offen“. Heute
    /// abgehakte stehen zusätzlich bei „Erledigt heute“.
    var onDemand: [TodoTask] = []
    /// Kommende Runden (und für frühere Tage abgehakte, bis der Abgleich die
    /// nächste Fälligkeit bringt).
    var later: [TodoTask] = []
    /// Heute abgehakt, auch wenn die nächste Fälligkeit schon gesetzt ist. Die
    /// Ansichten zeigen dazu je Haken eine Zeile (`ticks`).
    var doneToday: [TodoTask] = []
    /// Gewöhnliche Aufgaben ohne Punkte.
    var other: [TodoTask] = []

    /// Nur mit Aufgaben mit Punkten lohnt sich die Trennung.
    var isSplit: Bool {
        !due.isEmpty || !thisWeek.isEmpty || !thisMonth.isEmpty || !once.isEmpty || !onDemand.isEmpty
            || !later.isEmpty || !doneToday.isEmpty
    }

    /// Was bei „x offen“ zählt: Heute dran und alles ohne Punkte.
    var openCount: Int { due.count + other.count }

    /// Die Zeilen von „Erledigt heute“: je Haken von heute eine. Erst die
    /// eigenen, dann die der anderen je Person beisammen, jeweils der neueste
    /// zuerst. Ausgelassene Runden sind keine Haken.
    @MainActor
    func ticks(
        completions: [TaskCompletion], me: UUID?, today: String = PlainDay.string(from: .now)
    ) -> [ChoreTick] {
        ticks(index: TaskCompletionIndex(completions), me: me, today: today)
    }

    @MainActor
    func ticks(
        index: TaskCompletionIndex, me: UUID?, today: String = PlainDay.string(from: .now)
    ) -> [ChoreTick] {
        doneToday.flatMap { task in
            index[task.id]
                .filter { $0.doneOn == today && !$0.isSkipped }
                .map { ChoreTick(task: task, completion: $0) }
        }
        .sorted { left, right in
            // Gleiche Regel wie auf der Uhr: die anderen nach Namen, nicht nach Konto-ID.
            let (a, b) = (left.completion, right.completion)
            return DoneTodayOrder.precedes(
                (isOwn: a.userID == me, name: ChoreNames.name(for: a.userID, me: me), at: a.createdAt),
                (isOwn: b.userID == me, name: ChoreNames.name(for: b.userID, me: me), at: b.createdAt)
            )
        }
    }

    /// `tasks` sind die offenen Aufgaben in ihrer Reihenfolge.
    @MainActor
    init(
        _ tasks: [TodoTask], in list: TodoList, completions: [TaskCompletion],
        today: String = PlainDay.string(from: .now)
    ) {
        self.init(tasks, in: list, index: TaskCompletionIndex(completions), today: today)
    }

    /// Wie oben, mit schon nach Aufgabe gruppierten Erledigungen: Jede Aufgabe
    /// sieht nur ihre eigenen, statt mehrmals alle zu durchsuchen.
    @MainActor
    init(
        _ tasks: [TodoTask], in list: TodoList, index: TaskCompletionIndex,
        today: String = PlainDay.string(from: .now)
    ) {
        var completeWeek: [TodoTask] = []
        var completeMonth: [TodoTask] = []
        for task in tasks {
            guard task.isChore(in: list) else {
                other.append(task)
                continue
            }
            let completions = index[task.id]
            if task.recurrence == .once {
                // Erledigt: am Tag des Hakens unter „Erledigt heute“, danach
                // nicht mehr unter den offenen (sondern bei den erledigten).
                if task.isOnceDone(completions: completions) {
                    if completions.contains(where: { $0.doneOn == today && !$0.isSkipped && $0.dueOn == task.nextDue }) {
                        doneToday.append(task)
                    }
                } else if let day = task.onceDay() {
                    if day <= today { due.append(task) } else { later.append(task) }
                } else {
                    once.append(task)
                }
                continue
            }
            if task.recurrence == .onDemand {
                onDemand.append(task)
                if completions.contains(where: { $0.taskID == task.id && $0.doneOn == today && !$0.isSkipped }) {
                    doneToday.append(task)
                }
                continue
            }
            // Ausgelassen ist nicht erledigt: Die Runde von heute steht weiter dran.
            if completions.contains(where: { $0.taskID == task.id && $0.doneOn == today && !$0.isSkipped }) {
                doneToday.append(task)
                continue
            }
            if let count = task.count(completions: completions, today: today) {
                if count.isTight {
                    due.append(task)
                } else if task.recurrence == .perWeek {
                    if count.isComplete { completeWeek.append(task) } else { thisWeek.append(task) }
                } else {
                    if count.isComplete { completeMonth.append(task) } else { thisMonth.append(task) }
                }
                continue
            }
            // Abgehakt oder ausgelassen: Bis der Abgleich die nächste Fälligkeit
            // bringt, gilt die Runde als erledigt.
            let isDue = task.nextDue.map { next in
                next <= today && !completions.contains { $0.taskID == task.id && $0.dueOn == next }
            } ?? false
            if isDue { due.append(task) } else { later.append(task) }
        }
        thisWeek += completeWeek
        thisMonth += completeMonth
    }
}
