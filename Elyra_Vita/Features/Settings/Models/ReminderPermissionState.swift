import Foundation
import UserNotifications

// MARK: - ReminderPermissionState

/// Ob Erinnerungen (Mitteilungen der Gewohnheiten) erscheinen dürfen.
enum ReminderPermissionState: Equatable {
    case unknown
    case notDetermined
    case allowed
    case denied

    init(_ status: UNAuthorizationStatus) {
        switch status {
        case .authorized, .provisional, .ephemeral: self = .allowed
        case .denied: self = .denied
        case .notDetermined: self = .notDetermined
        @unknown default: self = .unknown
        }
    }

    var title: String {
        switch self {
        case .unknown: "–"
        case .notDetermined: "Noch nicht erlaubt"
        case .allowed: "Erlaubt"
        case .denied: "Ausgeschaltet"
        }
    }

    var footer: String {
        switch self {
        case .denied:
            "Mitteilungen sind in den iPhone-Einstellungen ausgeschaltet. Ohne sie erscheinen keine Erinnerungen an Gewohnheiten."
        default:
            "Uhrzeiten legst du bei jeder Gewohnheit im Tab „Gewohnheiten“ fest."
        }
    }
}
