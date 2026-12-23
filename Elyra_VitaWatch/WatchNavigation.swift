import SwiftUI

/// Navigationspfad der Uhr-App und die Rückkehr zur Startseite (Regel in `WatchHomeReturn`).
///
/// Die Uhr macht beim Wechsel in den Hintergrund ein Bild der App und zeigt es beim
/// Wiederöffnen, bis die App selbst zeichnet. Kehrt die App schon beim Wechsel in den
/// Hintergrund zur Startseite zurück, zeigt dieses Bild die Startseite: Beim Wiederöffnen
/// blitzt keine alte Seite auf.
@MainActor @Observable
final class WatchNavigation {
    var path: [WatchRoute] = []
    /// Wechselt bei jeder Rückkehr zur Startseite. Die Startseite baut ihre Liste damit
    /// neu auf und steht wieder ganz oben, samt großem Titel. Beim normalen Zurück bleibt
    /// die Position.
    private(set) var homeGeneration = 0

    /// Einkauf oder Aufgaben sind offen, samt Unterseiten.
    var isListOpen: Bool {
        path.first.map { !$0.returnsToStartQuickly } ?? false
    }

    /// Antippen einer Komplikation: Deren Seite gilt.
    func open(_ route: WatchRoute) {
        path = [route]
    }

    func scenePhaseChanged(to phase: ScenePhase) {
        // Arm gesenkt (inaktiv): Die Seite bleibt sichtbar, nichts ändert sich.
        if phase == .background { startOverIfDue(.background) }
    }

    /// Die Uhr macht im Hintergrund ein Bild der App. `true`, wenn es die
    /// Startseite zeigt.
    func prepareSnapshot(reason: SnapshotData.SnapshotReason) -> Bool {
        switch reason {
        case .returnToDefaultState: startOverIfDue(.longBreak)
        case .appBackgrounded: startOverIfDue(.background)
        default: break
        }
        return path.isEmpty
    }

    private func startOverIfDue(_ moment: WatchHomeReturn.Moment) {
        guard WatchHomeReturn.startsOver(path: path, at: moment) else { return }
        withoutAnimation {
            path = []
            homeGeneration += 1
        }
    }

    /// Kein Zurückgleiten von der alten Seite.
    private func withoutAnimation(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }
}
