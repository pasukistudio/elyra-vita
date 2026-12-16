import SwiftUI
import WatchConnectivity

@main
struct Elyra_VitaWatchApp: App {
    @State private var store: WatchWeightStore
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Die Sitzung startet mit der App, nicht mit der Ansicht: Antworten des
        // iPhones kommen auch an, wenn die Uhr-App nur im Hintergrund geweckt wird.
        let store = WatchWeightStore()
        store.start()
        _store = State(initialValue: store)
    }

    var body: some Scene {
        WindowGroup {
            WatchHomeView()
                .environment(store)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { store.flush() }
                }
                // Nur solange die App vorne ist; beim Verlassen endet die Schleife.
                .task(id: scenePhase == .active) {
                    guard scenePhase == .active else { return }
                    await store.keepFlushingWhileWaiting()
                }
        }
        .backgroundTask(.watchConnectivity) {
            // Gibt der Sitzung Zeit, die wartenden Antworten zu übergeben.
            for _ in 0..<100 where WCSession.default.hasContentPending {
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
}
