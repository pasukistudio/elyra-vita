import Foundation

/// Ob die Person ihre Gewohnheiten abgleichen möchte (#27). Gewohnheiten haben
/// oft mit der Gesundheit zu tun, deshalb fragt die App einmal ausdrücklich,
/// je Konto und Gerät. Ohne Antwort geht nichts hoch.
nonisolated enum HabitSyncConsent {
    enum Choice: String {
        case undecided
        case on
        case off
    }

    /// Was beim Einschalten mit gleichen Gewohnheiten geschieht
    /// (`HabitFirstMerge`). Steht überall, wo sich der Abgleich einschalten lässt.
    static let mergeNotice = "Gewohnheiten mit gleichem Namen und gleicher Wiederholung werden eins. Alle Haken bleiben. Uhrzeit, Farbe, Health-Ziel, Pausen und Notiz gelten dann so, wie sie schon in deinem Konto stehen."

    /// Ob die App den Abgleich überhaupt anbietet. Vorerst nur in
    /// Entwicklungsversionen: Vor der Freigabe fehlen noch das Löschen der
    /// Gewohnheiten vom Server und die rechtliche Klärung (#27).
    static var isOffered: Bool {
        #if DEBUG
            true
        #else
            false
        #endif
    }

    static func choice(for user: UUID, in defaults: UserDefaults = .standard) -> Choice {
        defaults.string(forKey: key(user)).flatMap(Choice.init(rawValue:)) ?? .undecided
    }

    static func set(_ choice: Choice, for user: UUID, in defaults: UserDefaults = .standard) {
        defaults.set(choice.rawValue, forKey: key(user))
    }

    /// Nach dem Löschen des Kontos: nichts mehr davon merken.
    static func forget(_ user: UUID, in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(user))
    }

    /// Ob dieses Konto hier Gewohnheiten abgleicht.
    static func isEnabled(for user: UUID, in defaults: UserDefaults = .standard) -> Bool {
        isOffered && choice(for: user, in: defaults) == .on
    }

    private static func key(_ user: UUID) -> String {
        "habitSync.choice.\(SyncFormat.key(user))"
    }
}
