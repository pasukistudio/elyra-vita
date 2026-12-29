import Foundation

// Daten für die Komplikationen: Die Uhr-App schreibt sie in die App-Gruppe,
// die Widget-Erweiterung liest sie. Nur Foundation, für iPhone-Tests, Uhr und Erweiterung.

/// Was die Widgets zeigen. Jeder Bereich kennt seinen Tag, damit ein alter
/// Stand nicht als heutiger erscheint.
nonisolated struct WatchWidgetSnapshot: Codable, Equatable, Sendable {
    struct Water: Codable, Equatable, Sendable {
        var day: Date
        var totalMilliliters: Int
        var goalMilliliters: Int?
    }

    struct Habit: Codable, Equatable, Sendable {
        var name: String
        var isDone: Bool
        /// Uhrzeit in Minuten ab Mitternacht; `nil` ohne Uhrzeit.
        var minutes: Int? = nil
    }

    struct Habits: Codable, Equatable, Sendable {
        var day: Date
        var items: [Habit]
        /// `true`, wenn die Einträge ihre Uhrzeit mitbringen. Stände älterer
        /// Versionen kennen keine; dort gilt alles Offene als dran (wie früher).
        var hasTimes: Bool? = nil
        /// Plan des folgenden Tages, damit morgens nicht „Nicht geladen“ steht.
        var nextDay: Date? = nil
        var nextItems: [Habit]? = nil

        var doneCount: Int { items.filter(\.isDone).count }
        var openNames: [String] { items.filter { !$0.isDone }.map(\.name) }
    }

    var water: Water?
    var habits: Habits?

    /// `nil`: noch nie geladen. Ein Stand von einem anderen Tag zählt 0; das
    /// Tagesziel gilt weiter.
    func water(on date: Date, calendar: Calendar = .current) -> Water? {
        guard var shown = water else { return nil }
        if !calendar.isDate(shown.day, inSameDayAs: date) {
            shown.day = calendar.startOfDay(for: date)
            shown.totalMilliliters = 0
        }
        return shown
    }

    /// `nil`: für diesen Tag noch nicht geladen. Welche Gewohnheiten fällig
    /// sind, weiß nur das iPhone; am Folgetag gilt sein mitgeschickter Plan.
    func habits(on date: Date, calendar: Calendar = .current) -> Habits? {
        guard let habits else { return nil }
        if calendar.isDate(habits.day, inSameDayAs: date) { return habits }
        if let nextDay = habits.nextDay, let nextItems = habits.nextItems,
           calendar.isDate(nextDay, inSameDayAs: date) {
            return Habits(day: nextDay, items: nextItems, hasTimes: habits.hasTimes)
        }
        return nil
    }
}

// MARK: - Was jetzt dran ist

/// Wann eine offene Gewohnheit „dran“ ist: ab 30 Minuten vor ihrer Uhrzeit
/// (Überfälliges bleibt dran), ohne Uhrzeit ab 18 Uhr. Gilt für Widgets und
/// die Heute-Seite der Uhr.
nonisolated enum HabitAgenda {
    /// So früh vor der Uhrzeit gilt eine Gewohnheit als dran.
    static let lookaheadMinutes = 30
    /// Ab dann gelten Gewohnheiten ohne Uhrzeit als dran.
    static let untimedMinutes = 18 * 60
    /// So lange nach der Uhrzeit ist eine offene Gewohnheit frisch dran,
    /// danach gilt sie als verpasst.
    static let graceMinutes = 60

    enum Slot: Int, Comparable, Sendable {
        case now, later, done

        static func < (lhs: Slot, rhs: Slot) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// Minute des Tages, ab der eine offene Gewohnheit dran ist.
    static func startMinute(for minutes: Int?) -> Int {
        guard let minutes else { return untimedMinutes }
        return max(minutes - lookaheadMinutes, 0)
    }

    /// Uhrzeit, die als „Nächste“ gezeigt wird; ohne eigene die 18 Uhr.
    static func shownMinute(for minutes: Int?) -> Int {
        minutes ?? untimedMinutes
    }

    static func slot(isDone: Bool, minutes: Int?, atMinute minute: Int) -> Slot {
        if isDone { return .done }
        return startMinute(for: minutes) <= minute ? .now : .later
    }

    static func minuteOfDay(_ date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// Jetzt dran, dann später, dann erledigt; innerhalb nach Uhrzeit (ohne
    /// Uhrzeit zuletzt), sonst in der gelieferten Reihenfolge.
    static func sorted<Item>(
        _ items: [Item],
        atMinute minute: Int,
        isDone: (Item) -> Bool,
        minutes: (Item) -> Int?
    ) -> [Item] {
        items.enumerated()
            .map { (offset: $0.offset, item: $0.element,
                    slot: slot(isDone: isDone($0.element), minutes: minutes($0.element), atMinute: minute),
                    time: minutes($0.element) ?? Int.max) }
            .sorted { ($0.slot, $0.time, $0.offset) < ($1.slot, $1.time, $1.offset) }
            .map(\.item)
    }

    /// Liest Uhrzeiten wie „08:00“, „8:00 PM“ oder „20.00 Uhr“ älterer Stände.
    static func minutes(fromClockText text: String) -> Int? {
        let numbers = text.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard numbers.count >= 2, var hour = numbers.first, let minute = numbers.dropFirst().first,
              (0 ... 23).contains(hour), (0 ... 59).contains(minute) else { return nil }
        let lower = text.lowercased()
        if lower.contains("pm") || lower.contains("p.m."), hour < 12 { hour += 12 }
        if lower.contains("am") || lower.contains("a.m."), hour == 12 { hour = 0 }
        return hour * 60 + minute
    }

    /// „18:00“ nach Einstellung des Geräts.
    static func clockText(minutes: Int, calendar: Calendar = .current) -> String {
        let components = DateComponents(hour: minutes / 60, minute: minutes % 60)
        return calendar.date(from: components)?.formatted(date: .omitted, time: .shortened) ?? ""
    }
}

// MARK: - Wichtigkeit im Smart-Stapel

/// Wie wichtig das Gewohnheiten-Widget gerade ist.
nonisolated enum HabitUrgency: Int, Comparable, Sendable {
    case none, missed, due

    static func < (lhs: HabitUrgency, rhs: HabitUrgency) -> Bool { lhs.rawValue < rhs.rawValue }

    init(habits: WatchWidgetSnapshot.Habits?, at date: Date, calendar: Calendar = .current) {
        let minute = HabitAgenda.minuteOfDay(date, calendar: calendar)
        var urgency = HabitUrgency.none
        for item in habits?.items ?? [] where !item.isDone {
            // Ältere Stände ohne Uhrzeiten: offen, aber nicht zeitlich dringend.
            guard habits?.hasTimes == true else {
                urgency = max(urgency, .missed)
                continue
            }
            if minute >= HabitAgenda.shownMinute(for: item.minutes) + HabitAgenda.graceMinutes {
                urgency = max(urgency, .missed)
            } else if minute >= HabitAgenda.startMinute(for: item.minutes) {
                urgency = .due
            }
        }
        self = urgency
    }

    /// Zeiträume, in denen eine offene Gewohnheit frisch dran ist (heute und,
    /// mit dem mitgeschickten Plan, morgen). Verpasstes zählt nicht dazu, damit
    /// das Widget nicht den ganzen Tag oben liegt.
    static func dueIntervals(
        for snapshot: WatchWidgetSnapshot,
        after date: Date,
        calendar: Calendar = .current
    ) -> [DateInterval] {
        let today = calendar.startOfDay(for: date)
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) else { return [] }
        var intervals: [DateInterval] = []
        for day in [today, tomorrow] {
            guard let habits = snapshot.habits(on: day, calendar: calendar), habits.hasTimes == true else { continue }
            for item in habits.items where !item.isDone {
                let end = HabitAgenda.shownMinute(for: item.minutes) + HabitAgenda.graceMinutes
                if let from = calendar.date(
                    byAdding: .minute, value: HabitAgenda.startMinute(for: item.minutes), to: day
                ), let to = calendar.date(byAdding: .minute, value: end, to: day), to > date {
                    intervals.append(DateInterval(start: from, end: to))
                }
            }
        }
        // Überlappendes zusammenfassen.
        return intervals.sorted { $0.start < $1.start }.reduce(into: []) { merged, next in
            if let last = merged.last, next.start <= last.end {
                merged[merged.count - 1] = DateInterval(start: last.start, end: max(last.end, next.end))
            } else {
                merged.append(next)
            }
        }
    }
}

/// Was das Gewohnheiten-Widget zu einem Zeitpunkt zeigt.
nonisolated struct HabitGlance: Equatable, Sendable {
    enum State: Equatable, Sendable {
        /// Für diesen Tag noch kein Stand.
        case notLoaded
        /// Heute ist nichts fällig.
        case nothingDue
        /// Alles von heute erledigt.
        case allDone
        /// Offene, die jetzt dran sind (Überfälliges zuerst).
        case now([WatchWidgetSnapshot.Habit])
        /// Nichts dran: die nächste offene mit ihrer Uhrzeit.
        case next(WatchWidgetSnapshot.Habit, minute: Int)
    }

    var state: State
    var done: Int
    var total: Int

    var fraction: Double { total > 0 ? Double(done) / Double(total) : 0 }

    /// Anzahl „jetzt dran“.
    var nowCount: Int {
        if case let .now(items) = state { return items.count }
        return 0
    }

    init(habits: WatchWidgetSnapshot.Habits?, at date: Date, calendar: Calendar = .current) {
        guard let habits else {
            self.init(state: .notLoaded, done: 0, total: 0)
            return
        }
        let done = habits.doneCount
        let total = habits.items.count
        let open = habits.items.filter { !$0.isDone }
        guard total > 0 else {
            self.init(state: .nothingDue, done: 0, total: 0)
            return
        }
        guard !open.isEmpty else {
            self.init(state: .allDone, done: done, total: total)
            return
        }
        // Ältere Stände ohne Uhrzeiten: alles Offene ist dran, wie früher.
        guard habits.hasTimes == true else {
            self.init(state: .now(open), done: done, total: total)
            return
        }
        let minute = HabitAgenda.minuteOfDay(date, calendar: calendar)
        let sorted = HabitAgenda.sorted(open, atMinute: minute, isDone: \.isDone, minutes: \.minutes)
        let current = sorted.filter {
            HabitAgenda.slot(isDone: false, minutes: $0.minutes, atMinute: minute) == .now
        }
        if !current.isEmpty {
            self.init(state: .now(current), done: done, total: total)
            return
        }
        // Die früheste nach ihrer gezeigten Uhrzeit; bei Gleichstand die mit eigener Uhrzeit.
        let next = sorted.min {
            (HabitAgenda.shownMinute(for: $0.minutes), $0.minutes == nil ? 1 : 0)
                < (HabitAgenda.shownMinute(for: $1.minutes), $1.minutes == nil ? 1 : 0)
        }!
        self.init(state: .next(next, minute: HabitAgenda.shownMinute(for: next.minutes)), done: done, total: total)
    }

    init(state: State, done: Int, total: Int) {
        self.state = state
        self.done = done
        self.total = total
    }

    /// Zeitpunkte, zu denen sich Anzeige oder Wichtigkeit ohne neuen Stand
    /// ändern: wenn eine offene Gewohnheit dran wird oder als verpasst gilt, an
    /// Mitternacht und – mit dem Plan des
    /// Folgetags – auch an dessen Zeitpunkten. Nur nach `date`, aufsteigend.
    static func changeDates(
        for snapshot: WatchWidgetSnapshot,
        after date: Date,
        calendar: Calendar = .current
    ) -> [Date] {
        let today = calendar.startOfDay(for: date)
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) else { return [] }
        var dates: Set<Date> = [tomorrow]
        for day in [today, tomorrow] {
            guard let habits = snapshot.habits(on: day, calendar: calendar), habits.hasTimes == true else { continue }
            for item in habits.items where !item.isDone {
                let missed = HabitAgenda.shownMinute(for: item.minutes) + HabitAgenda.graceMinutes
                for minute in [HabitAgenda.startMinute(for: item.minutes), missed] {
                    if let change = calendar.date(byAdding: .minute, value: minute, to: day) {
                        dates.insert(change)
                    }
                }
            }
        }
        return dates.filter { $0 > date }.sorted()
    }
}

/// Kennungen der Komplikationen.
nonisolated enum WatchWidgetKind {
    static let water = "de.pasukistudio.elyra-vita.water"
    static let habits = "de.pasukistudio.elyra-vita.habits"

    /// Welche Komplikationen etwas anderes zeigen.
    static func changed(from old: WatchWidgetSnapshot, to new: WatchWidgetSnapshot) -> [String] {
        (old.water == new.water ? [] : [water]) + (old.habits == new.habits ? [] : [habits])
    }
}

/// Speicher des Stands in der App-Gruppe.
nonisolated enum WatchWidgetStorage {
    static let appGroup = "group.de.pasukistudio.elyra-vita.watch"
    private static let key = "widget.snapshot"

    static var defaults: UserDefaults? { UserDefaults(suiteName: appGroup) }

    static func load(from defaults: UserDefaults? = defaults) -> WatchWidgetSnapshot {
        guard let data = defaults?.data(forKey: key),
              let snapshot = try? JSONDecoder().decode(WatchWidgetSnapshot.self, from: data) else {
            return WatchWidgetSnapshot()
        }
        return snapshot
    }

    /// Ändert den Stand und speichert ihn. `true`, wenn sich etwas geändert hat
    /// (nur dann müssen die Widgets neu laden).
    @discardableResult
    static func update(
        in defaults: UserDefaults? = defaults,
        _ change: (inout WatchWidgetSnapshot) -> Void
    ) -> Bool {
        let old = load(from: defaults)
        var new = old
        change(&new)
        guard new != old, let data = try? JSONEncoder().encode(new) else { return false }
        defaults?.set(data, forKey: key)
        return true
    }
}

/// Ziel beim Antippen eines Widgets.
nonisolated enum WatchRoute: String, Hashable, CaseIterable, Sendable {
    case water = "wasser"
    case habits = "gewohnheiten"
    case shopping = "einkauf"
    case todos = "aufgaben"
    case weight = "gewicht"

    private static let scheme = "elyravita-watch"

    var url: URL { URL(string: "\(Self.scheme)://\(rawValue)")! }

    init?(url: URL) {
        guard url.scheme == Self.scheme, let host = url.host() else { return nil }
        self.init(rawValue: host)
    }
}

extension WatchRoute {
    /// Eingabeseite (Wasser, Gewicht, Gewohnheiten abhaken): Hier will man kurz etwas
    /// eintragen. Verlässt man die App, beginnt sie sofort wieder auf der Startseite.
    /// Listen (Einkauf, Aufgaben) bleiben stehen, damit man im Laden genau dort weitermacht;
    /// für sie gilt Apples Frist.
    var returnsToStartQuickly: Bool {
        switch self {
        case .water, .habits, .weight: true
        case .shopping, .todos: false
        }
    }
}

/// Wann die Uhr-App wieder auf der Startseite (ganz oben) beginnt. Zwei Fristen:
/// - Eingabeseiten und die Startseite selbst: sofort, wenn die App in den Hintergrund
///   geht (Krone gedrückt, Hand aufgelegt oder die Zeit „Zurück zur Uhr“ abgelaufen).
///   Arm nur gesenkt heißt inaktiv: Die Seite bleibt.
/// - Listen: Apples Frist. Die Seite bleibt, bis die Uhr nach einer Stunde ohne
///   Bedienung um die Grundansicht bittet (Bild mit Grund `returnToDefaultState`).
/// Maßgeblich ist die erste Seite nach der Startseite; Unterseiten einer Liste
/// folgen der Liste.
nonisolated enum WatchHomeReturn {
    enum Moment: Sendable {
        /// Die App geht in den Hintergrund.
        case background
        /// Die Uhr bittet nach einer Stunde ohne Bedienung um die Grundansicht.
        case longBreak
    }

    /// `true`, wenn die App jetzt zur Startseite zurückkehrt.
    static func startsOver(path: [WatchRoute], at moment: Moment) -> Bool {
        switch moment {
        case .longBreak: true
        case .background: path.first?.returnsToStartQuickly ?? true
        }
    }
}
