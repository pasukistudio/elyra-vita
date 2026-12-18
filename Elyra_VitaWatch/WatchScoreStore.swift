import Foundation
import Observation

/// Monatswertung der Haushaltspunkte, wie das iPhone sie zuletzt schickte.
/// Die Uhr rechnet nichts hoch: Punkte zählen erst, wenn das iPhone sie meldet.
@Observable
final class WatchScoreStore {
    private static let stateKey = "watch.scoreState"

    /// nil: noch nie ein Stand vom iPhone.
    private(set) var state: WatchScoreState?

    init() {
        state = WatchDefaults.load(WatchScoreState.self, key: Self.stateKey)
        #if DEBUG
        if WatchChoreDemo.isRequested {
            state = WatchChoreDemo.scoreState()
        }
        #endif
    }

    func apply(state received: WatchScoreState) {
        state = received
        WatchDefaults.save(received, key: Self.stateKey)
    }

    func status(now: Date = .now) -> WatchScoreFormat.Status {
        WatchScoreFormat.status(state, now: now)
    }
}

/// Schalter für die Punktekarte auf der Startseite. Standard: an. Zum
/// Ausblenden ohne Code zu löschen `isEnabled` auf `false` setzen oder in den
/// Standardwerten `watch.scoreCardEnabled` auf `false`.
enum WatchScoreFeature {
    static let defaultsKey = "watch.scoreCardEnabled"
    static let enabledByDefault = true

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? enabledByDefault
    }
}
