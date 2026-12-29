import Foundation

/// Wie frisch die Daten anderer dort sein müssen, wo die Person gerade hinschaut.
nonisolated enum SyncFreshness: Equatable, Sendable {
    /// Aufgaben, Einkauf oder Gewohnheiten sind offen: Haken anderer Personen
    /// und Geräte sollen gleich zu sehen sein.
    case live
    /// Geteiltes steht am Rand (Aufgaben auf Heute, geteilte Rezepte).
    case glance
    /// Nichts von anderen zu sehen.
    case idle

    /// Welche Frische die sichtbare Seite braucht. Der Haushalt in den
    /// Einstellungen lädt beim Öffnen selbst und danach alle fünf Minuten.
    static func of(section: AppSection, sharesTasks: Bool, sharesRecipes: Bool) -> SyncFreshness {
        switch section {
        case .habits, .tasks, .shopping: .live
        case .overview: sharesTasks ? .glance : .idle
        case .recipes: sharesRecipes ? .glance : .idle
        }
    }
}

/// Takt des Abgleichs bei geöffneter App. Ohne Uhr und Netz, damit er sich testen lässt.
nonisolated enum SyncCadence {
    /// Abstand zum nächsten Lauf. Im Stromsparmodus doppelt; nach jedem Fehler
    /// verdoppelt bis zu einer Obergrenze.
    static func interval(_ freshness: SyncFreshness, failures: Int, isLowPower: Bool) -> TimeInterval {
        let (base, limit): (TimeInterval, TimeInterval) = switch freshness {
        case .live: (45, 180)
        case .glance: (120, 480)
        case .idle: (300, 900)
        }
        let normal = isLowPower ? base * 2 : base
        guard failures > 0 else { return normal }
        return max(normal, min(normal * pow(2, Double(min(failures, 10))), limit))
    }

    /// Wie lange noch bis zum nächsten Lauf; 0 heißt jetzt. Eine zurückgestellte
    /// Uhrzeit soll den Abgleich nicht aufhalten.
    static func wait(lastRunAt: Date?, now: Date, interval: TimeInterval) -> TimeInterval {
        guard let lastRunAt, lastRunAt <= now else { return 0 }
        return max(0, interval - now.timeIntervalSince(lastRunAt))
    }

    /// So lange darf die App inaktiv sein (Kontrollzentrum, Mitteilungen,
    /// Anruf), ohne dass die Rückkehr als neues Öffnen gilt.
    static let shortPause: TimeInterval = 60

    /// Ob das Aktivwerden ein echtes Öffnen ist: dann sofort und vollständig
    /// abgleichen. Sonst läuft der Takt einfach weiter.
    static func isReturn(wasInBackground: Bool, inactiveSince: Date?, now: Date) -> Bool {
        guard !wasInBackground, let inactiveSince, inactiveSince <= now else { return true }
        return now.timeIntervalSince(inactiveSince) > shortPause
    }
}
