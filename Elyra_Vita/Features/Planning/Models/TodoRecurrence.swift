import Foundation
import Supabase

// MARK: - PlainDay

/// Ein Kalendertag ohne Uhrzeit und Zeitzone, wie die Datenbank ihn als `date`
/// speichert ("2026-12-19"). Umgerechnet wird immer im Kalender des Geräts.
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
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }()
}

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
    /// Einmalig: eine gewöhnliche Aufgabe ohne Punkte.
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

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "Einmalig"
        case .weekly: "Wochentag"
        case .interval: "Alle N Tage"
        case .perWeek: "Pro Woche"
        case .perMonth: "Pro Monat"
        case .onDemand: "Bei Bedarf"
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

    /// Abstand zwischen zwei Haken derselben Aufgabe „bei Bedarf“, wie
    /// `todo_tasks.cooldown_minutes` in der Datenbank (dort fest 30).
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

/// Stand einer Aufgabe „bei Bedarf“: Wann zuletzt abgehakt wurde und ab wann
/// es wieder geht. Gezählt wird wie auf dem Server ab dem letzten nicht
/// zurückgenommenen Haken (`created_at`, Zeit des Servers), egal von wem.
nonisolated struct ChoreOnDemand: Equatable {
    /// Zeitpunkt des letzten Hakens, nil, wenn es noch keinen gibt.
    let lastAt: Date?
    /// Haken von heute (Tag auf dem Gerät).
    let doneTodayCount: Int

    init(lastAt: Date?, doneTodayCount: Int) {
        self.lastAt = lastAt
        self.doneTodayCount = doneTodayCount
    }

    /// Ab wann der nächste Haken geht (unabhängig von jetzt); nil ohne Haken.
    var availableAt: Date? {
        lastAt.map { $0.addingTimeInterval(TimeInterval(TodoRecurrence.cooldownMinutes * 60)) }
    }

    /// Noch zu früh: der Zeitpunkt, ab dem es wieder geht; sonst nil.
    func waitsUntil(now: Date = .now) -> Date? {
        guard let availableAt, availableAt > now else { return nil }
        return availableAt
    }
}

extension TodoTask {
    var recurrence: TodoRecurrence {
        get { TodoRecurrence(rawValue: recurrenceRawValue) ?? .none }
        set { recurrenceRawValue = newValue.rawValue }
    }

    var isRecurring: Bool { recurrence != .none }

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

    /// Stand bei „bei Bedarf“, sonst nil. `completions` dürfen auch andere
    /// Aufgaben enthalten; ausgelassene zählen nicht (gibt es hier ohnehin nicht).
    func onDemand(completions: [TaskCompletion], today: String) -> ChoreOnDemand? {
        guard recurrence == .onDemand else { return nil }
        let mine = completions.filter { $0.taskID == id && !$0.isSkipped }
        return ChoreOnDemand(
            lastAt: mine.map(\.createdAt).max(),
            doneTodayCount: mine.filter { $0.doneOn == today }.count
        )
    }

    /// Die gewählten Wochentage bei "weekly" als Bitmaske; ohne eigene Auswahl
    /// (Stand vor den mehreren Tagen) der eine `weekday`. Sonst 0.
    var weekdays: Int {
        guard recurrence == .weekly else { return 0 }
        if WeekdayMask.isValid(weekdaysMask) { return weekdaysMask }
        return weekday.map(WeekdayMask.bit) ?? 0
    }

    /// Eine Aufgabe mit Punkten: wiederkehrend in einer Liste, die Punkte zählt.
    /// Sie wird über den Server abgehakt und bleibt immer offen.
    func isChore(in list: TodoList?) -> Bool {
        isRecurring && list?.countsPoints == true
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
        // „Bei Bedarf“ ist nie fällig und erinnert deshalb nie.
        self.reminderMinutes = recurrence == .onDemand ? nil : reminderMinutes.map { min(max($0, 0), 1439) }
        if recurrence == .none {
            nextDue = nil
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
        case .interval, .onDemand: return today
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
        case .none, .perWeek, .perMonth, .onDemand: 0
        }
        guard let earliest = PlainDay.adding(-early, to: nextDue) else { return nil }
        guard let lastDoneOn, let dayAfter = PlainDay.adding(1, to: lastDoneOn) else { return earliest }
        return max(earliest, dayAfter)
    }

    static func canComplete(
        recurrence: TodoRecurrence, intervalDays: Int, weekdays: Int, nextDue: String?, today: String,
        lastDoneOn: String? = nil
    ) -> Bool {
        guard recurrence != .none, let nextDue,
              let earliest = earliestDay(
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
        case .perWeek, .perMonth, .onDemand: return nextDue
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
        case .none, .perWeek, .perMonth, .onDemand:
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
    static func text(for error: Error, now: Date = .now, calendar: Calendar = .current) -> String {
        if error is URLError {
            return "Keine Verbindung. Zum Abhaken mit Punkten brauchst du Internet."
        }
        if let again = againAt(error) {
            return "Das wurde gerade erst abgehakt, \(ChoreFormat.again(again, now: now, calendar: calendar))."
        }
        return text(forServerMessage: error.localizedDescription)
    }

    /// Bei „too soon“ (bei Bedarf, unter 30 Minuten nach dem letzten Haken) nennt
    /// der Server im Detail den Zeitpunkt, ab dem es wieder geht (UTC).
    static func againAt(_ error: Error) -> Date? {
        guard error.localizedDescription.contains("too soon"),
              let details = (error as? PostgrestError)?.details else { return nil }
        return try? Date(details, strategy: .iso8601)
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
            ("too soon", "Das wurde gerade erst abgehakt. Derselbe Haken geht erst 30 Minuten danach wieder."),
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
                "completion was undone", "not due yet", "task cannot be skipped", "too soon"].contains { message.contains($0) }
    }

    static func isOffline(_ error: Error) -> Bool {
        error is URLError
    }
}

// MARK: - Heute und später

/// Offene Aufgaben einer Punkte-Liste, getrennt nach dem, was heute dran ist.
/// Reihenfolge der Trennungen: Heute dran, Diese Woche, Diesen Monat, Bei
/// Bedarf, Später, Ohne Punkte. Aufgaben mit Anzahl lassen sich an jedem Tag
/// abhaken und stehen deshalb vor den kommenden Runden.
struct ChoreDayGroups {
    /// Fällige und überfällige Aufgaben mit Punkten, dazu Aufgaben mit Anzahl,
    /// bei denen es knapp wird.
    var due: [TodoTask] = []
    /// x-mal pro Woche, noch nicht knapp; erreichte zuletzt.
    var thisWeek: [TodoTask] = []
    /// x-mal pro Monat, noch nicht knapp; erreichte zuletzt.
    var thisMonth: [TodoTask] = []
    /// Bei Bedarf: immer da, nie fällig, zählt nicht bei „offen“. Heute
    /// abgehakte stehen zusätzlich bei „Erledigt heute“.
    var onDemand: [TodoTask] = []
    /// Kommende Runden (und für frühere Tage abgehakte, bis der Abgleich die
    /// nächste Fälligkeit bringt).
    var later: [TodoTask] = []
    /// Heute abgehakt, auch wenn die nächste Fälligkeit schon gesetzt ist.
    var doneToday: [TodoTask] = []
    /// Gewöhnliche Aufgaben ohne Punkte.
    var other: [TodoTask] = []

    /// Nur mit Aufgaben mit Punkten lohnt sich die Trennung.
    var isSplit: Bool {
        !due.isEmpty || !thisWeek.isEmpty || !thisMonth.isEmpty || !onDemand.isEmpty || !later.isEmpty
            || !doneToday.isEmpty
    }

    /// Was bei „x offen“ zählt: Heute dran und alles ohne Punkte.
    var openCount: Int { due.count + other.count }

    /// `tasks` sind die offenen Aufgaben in ihrer Reihenfolge.
    @MainActor
    init(
        _ tasks: [TodoTask], in list: TodoList, completions: [TaskCompletion],
        today: String = PlainDay.string(from: .now)
    ) {
        var completeWeek: [TodoTask] = []
        var completeMonth: [TodoTask] = []
        for task in tasks {
            guard task.isChore(in: list) else {
                other.append(task)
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
