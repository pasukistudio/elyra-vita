import Foundation
import WatchKit

/// Rückmeldung zum zuletzt gespeicherten Eintrag (Gewicht, Wasser): wartet
/// aufs iPhone, bestätigt oder abgelehnt. Gleich für beide Warteschlangen.
struct WatchSaveFeedback {
    /// Der zuletzt gespeicherte Eintrag.
    private(set) var lastSavedID: UUID?
    /// Das iPhone hat den zuletzt gespeicherten Eintrag bestätigt.
    private(set) var lastSavedConfirmed = false
    /// Das iPhone hat einen Eintrag abgelehnt.
    var showsRejection = false

    /// Ein neuer Eintrag ist unterwegs.
    mutating func saving(_ id: UUID) {
        showsRejection = false
        lastSavedID = id
        lastSavedConfirmed = false
    }

    /// Der zuletzt gespeicherte Eintrag zählt nicht mehr (zurückgenommen).
    mutating func reset() {
        lastSavedID = nil
        lastSavedConfirmed = false
        showsRejection = false
    }

    /// Nimmt den beantworteten Eintrag aus der Warteschlange und meldet das
    /// Ergebnis. Antworten auf Unbekanntes ändern nichts; dann `false`.
    mutating func handle<Entry: Identifiable>(
        reply id: UUID, accepted: Bool, in queue: inout [Entry]
    ) -> Bool where Entry.ID == UUID {
        guard queue.contains(where: { $0.id == id }) else { return false }
        queue.removeAll { $0.id == id }
        if accepted {
            if id == lastSavedID {
                lastSavedConfirmed = true
                WKInterfaceDevice.current().play(.success)
            }
        } else {
            if id == lastSavedID { lastSavedID = nil }
            showsRejection = true
            WKInterfaceDevice.current().play(.failure)
        }
        return true
    }
}
