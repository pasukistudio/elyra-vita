import SwiftUI
import WatchKit

/// Navigationspfad der Uhr-App und die Rückkehr zur Startseite nach einer Pause.
///
/// Beim Verlassen macht die Uhr ein Bild der App und zeigt es beim Wiederöffnen,
/// bis die App selbst zeichnet. Ob dann die Startseite gilt, steht erst beim
/// Wiederöffnen fest. Damit nicht kurz die alte Seite aufblitzt, verdeckt die App
/// eine Unterseite beim Verlassen mit Schwarz; beim Wiederöffnen entscheidet sie
/// und deckt ohne Animation wieder auf. Die Startseite selbst bleibt sichtbar.
/// Weckt die Uhr die App nach Ablauf der Frist für ein neues Bild, kehrt sie schon
/// dann zur Startseite zurück und das Bild zeigt sie.
/// Nach Ablauf der Frist steht die Startseite wieder ganz oben, auch wenn sie
/// vorher weiter unten stand.
@MainActor @Observable
final class WatchNavigation {
    var path: [WatchRoute] = []
    /// Unterseite beim Verlassen verdeckt, bis beim Wiederöffnen entschieden ist.
    private(set) var isCovered = false
    /// Wechselt bei jeder Rückkehr nach Ablauf der Frist. Die Startseite baut
    /// ihre Liste damit neu auf und steht wieder ganz oben, samt großem Titel.
    /// Beim normalen Zurück und nach kurzer Pause bleibt die Position.
    private(set) var homeGeneration = 0
    private var homeReturn = WatchHomeReturn()

    /// Antippen einer Komplikation: Deren Seite gilt, auch nach langer Pause.
    func open(_ route: WatchRoute) {
        homeReturn.cancel()
        withoutAnimation { isCovered = false }
        path = [route]
    }

    func scenePhaseChanged(from old: ScenePhase, to phase: ScenePhase) {
        switch phase {
        case .active:
            comeBack()
        case .inactive where old == .background:
            // Wiederöffnen: so früh wie möglich, bevor die App wieder vorne ist.
            comeBack()
        case .background:
            homeReturn.leave(now: .now)
            withoutAnimation { isCovered = !path.isEmpty }
            WKApplication.shared().scheduleSnapshotRefresh(
                withPreferredDate: .now.addingTimeInterval(WatchHomeReturn.after),
                userInfo: nil
            ) { _ in }
        default:
            // Arm gesenkt: inaktiv, die Frist läuft, die Seite bleibt sichtbar.
            homeReturn.leave(now: .now)
        }
    }

    /// Die Uhr macht im Hintergrund ein Bild der App. `true`, wenn es die
    /// Startseite zeigt.
    func prepareSnapshot() -> Bool {
        if homeReturn.isDue(now: .now) {
            withoutAnimation {
                startOver()
                isCovered = false
            }
        }
        return path.isEmpty
    }

    private func comeBack() {
        let home = homeReturn.come(now: .now)
        withoutAnimation {
            if home { startOver() }
            isCovered = false
        }
    }

    /// Startseite, ganz oben.
    private func startOver() {
        path = []
        homeGeneration += 1
    }

    /// Kein Zurückgleiten von der alten Seite, kein Einblenden.
    private func withoutAnimation(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }
}
