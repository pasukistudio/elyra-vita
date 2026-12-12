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
    }

    struct Habits: Codable, Equatable, Sendable {
        var day: Date
        var items: [Habit]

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
    /// sind, weiß nur das iPhone.
    func habits(on date: Date, calendar: Calendar = .current) -> Habits? {
        guard let habits, calendar.isDate(habits.day, inSameDayAs: date) else { return nil }
        return habits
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
