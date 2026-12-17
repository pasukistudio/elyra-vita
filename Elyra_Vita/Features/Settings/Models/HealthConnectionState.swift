import Foundation
import HealthKit

// MARK: - HealthConnectionState

/// Verbindungsstand mit Apple Health für das Profil.
///
/// Apple Health verrät aus Datenschutzgründen nur, ob die App **schreiben** darf,
/// nicht, ob sie lesen darf. Der Stand richtet sich daher nach den Schreibrechten
/// (Gewicht, Wasser).
enum HealthConnectionState: Equatable {
    /// Apple Health gibt es auf diesem Gerät nicht (oder es ist im Test aus).
    case unavailable
    /// Noch nie gefragt.
    case notConnected
    /// Mindestens ein Schreibrecht ist erteilt.
    case connected
    /// Gefragt, aber abgelehnt; ändern nur in der Health-App.
    case denied

    /// Leitet den Stand aus den Schreibrechten ab.
    static func from(isAvailable: Bool, writeStatuses: [HKAuthorizationStatus]) -> Self {
        guard isAvailable else { return .unavailable }
        if writeStatuses.contains(.sharingAuthorized) { return .connected }
        if writeStatuses.isEmpty || writeStatuses.allSatisfy({ $0 == .notDetermined }) {
            return .notConnected
        }
        return .denied
    }

    var title: String {
        switch self {
        case .unavailable: "Nicht verfügbar"
        case .notConnected: "Nicht verbunden"
        case .connected: "Verbunden"
        case .denied: "Kein Zugriff"
        }
    }

    var footer: String {
        switch self {
        case .unavailable:
            "Apple Health ist auf diesem Gerät nicht verfügbar."
        case .notConnected:
            "Schritte, Energie und Gewicht erscheinen auf „Heute“ und in der Analyse. Gewicht und Wasser werden in Apple Health gesichert. Gewohnheiten können sich auf Wunsch mit Health-Werten selbst abhaken."
        case .connected:
            "Welche Daten geteilt werden, legst du in der Health-App unter „Teilen“ › „Apps“ fest."
        case .denied:
            "Der Zugriff ist ausgeschaltet. Erlaube ihn in der Health-App unter „Teilen“ › „Apps“ › „Elyra Vita“."
        }
    }

    /// Nur vor der ersten Frage kann die App selbst um Zugriff bitten.
    var canRequest: Bool { self == .notConnected }
}

extension HealthKitService {
    /// Aktueller Verbindungsstand anhand der Schreibrechte für Gewicht und Wasser.
    func connectionState() -> HealthConnectionState {
        guard !Self.isDisabledForCurrentProcess, HKHealthStore.isHealthDataAvailable() else {
            return .unavailable
        }
        let store = HKHealthStore()
        let statuses = [HKQuantityTypeIdentifier.bodyMass, .dietaryWater]
            .compactMap { HKObjectType.quantityType(forIdentifier: $0) }
            .map { store.authorizationStatus(for: $0) }
        return .from(isAvailable: true, writeStatuses: statuses)
    }
}
