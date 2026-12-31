import Foundation

/// Ob die Person ihre Gewohnheiten abgleichen möchte (#27). Gewohnheiten haben
/// oft mit der Gesundheit zu tun, deshalb fragt die App einmal ausdrücklich,
/// je Konto und Gerät. Ohne Antwort geht nichts hoch.
///
/// Der Server führt je Konto eine Nummer (`habit_sync.epoch`), die mit jedem
/// Löschen der Gewohnheiten steigt. Die Zustimmung gilt nur für die Nummer, mit
/// der sie gegeben wurde: Nach dem Löschen auf einem anderen Gerät endet sie
/// auch hier.
nonisolated enum HabitSyncConsent {
    enum Choice: Equatable {
        case undecided
        case on(epoch: Int)
        case off
        /// Aus, weil die Gewohnheiten auf einem anderen Gerät vom Server gelöscht wurden.
        case erasedElsewhere

        var isOn: Bool {
            if case .on = self { return true }
            return false
        }
    }

    /// Fassung der Frage und der Hinweise, die beim Einschalten zu sehen sind.
    /// Bei einer inhaltlichen Änderung erhöhen; der Server hält sie fest.
    static let version = 1

    /// Was beim Einschalten mit gleichen Gewohnheiten geschieht
    /// (`HabitFirstMerge`). Steht überall, wo sich der Abgleich einschalten lässt.
    static let mergeNotice = "Gewohnheiten mit gleichem Namen und gleicher Wiederholung werden eins. Alle Haken bleiben. Uhrzeit, Farbe, Health-Ziel, Pausen und Notiz gelten dann so, wie sie schon in deinem Konto stehen. Hast du eine gemeinsame Gewohnheit auf zwei Geräten geändert, gilt die neuere Änderung."

    /// Ob die App den Abgleich überhaupt anbietet. Vorerst nur in
    /// Entwicklungsversionen: Vor der Freigabe fehlt noch die rechtliche
    /// Klärung (#27).
    static var isOffered: Bool {
        #if DEBUG
            true
        #else
            false
        #endif
    }

    /// Alles steht in einem Wert, damit Zustimmung und Nummer nie auseinanderlaufen.
    static func choice(for user: UUID, in defaults: UserDefaults = .standard) -> Choice {
        let parts = defaults.string(forKey: key(user))?.split(separator: "/") ?? []
        switch parts.first {
        case "on":
            // Ohne Nummer (frühere Entwicklungsversionen) wird neu gefragt.
            guard parts.count == 2, let epoch = Int(parts[1]) else { return .undecided }
            return .on(epoch: epoch)
        case "off": return .off
        case "erased": return .erasedElsewhere
        default: return .undecided
        }
    }

    static func set(_ choice: Choice, for user: UUID, in defaults: UserDefaults = .standard) {
        let text: String? = switch choice {
        case .undecided: nil
        case let .on(epoch): "on/\(epoch)"
        case .off: "off"
        case .erasedElsewhere: "erased"
        }
        defaults.set(text, forKey: key(user))
    }

    /// Der Server kennt diese Zustimmung nicht mehr. Nur, wenn hier noch
    /// dieselbe gilt: Inzwischen kann die Person neu eingeschaltet haben.
    static func markErased(epoch: Int, for user: UUID, in defaults: UserDefaults = .standard) {
        guard choice(for: user, in: defaults) == .on(epoch: epoch) else { return }
        set(.erasedElsewhere, for: user, in: defaults)
    }

    /// Nach dem Löschen des Kontos: nichts mehr davon merken.
    static func forget(_ user: UUID, in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(user))
    }

    /// Die Nummer, mit der dieses Konto hier Gewohnheiten abgleicht; nil heißt aus.
    static func epoch(for user: UUID, in defaults: UserDefaults = .standard) -> Int? {
        guard isOffered, case let .on(epoch) = choice(for: user, in: defaults) else { return nil }
        return epoch
    }

    private static func key(_ user: UUID) -> String {
        "habitSync.choice.\(SyncFormat.key(user))"
    }
}
