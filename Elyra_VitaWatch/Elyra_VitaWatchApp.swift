import SwiftUI
import WatchConnectivity

@main
struct Elyra_VitaWatchApp: App {
    @State private var store: WatchWeightStore
    @State private var navigation: WatchNavigation
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Die Sitzung startet mit der App, nicht mit der Ansicht: Antworten des
        // iPhones kommen auch an, wenn die Uhr-App nur im Hintergrund geweckt wird.
        let store = WatchWeightStore()
        store.start()
        _store = State(initialValue: store)
        let navigation = WatchNavigation()
        #if DEBUG
        if WatchChoreDemo.isRequested, let page = WatchChoreDemo.page {
            navigation.open(page)
        }
        #endif
        _navigation = State(initialValue: navigation)
    }

    var body: some Scene {
        WindowGroup {
            WatchHomeView()
                .environment(store)
                .environment(navigation)
                #if DEBUG
                .transformEnvironment(\.dynamicTypeSize) { size in
                    if WatchChoreDemo.isRequested, WatchChoreDemo.isSmall { size = .large }
                    if WatchChoreDemo.isRequested, let demo = WatchChoreDemo.textSize { size = demo }
                }
                .frame(
                    width: WatchChoreDemo.isRequested && WatchChoreDemo.isSmall ? 162 : nil,
                    height: WatchChoreDemo.isRequested && WatchChoreDemo.isSmall ? 197 : nil
                )
                #endif
                .onChange(of: scenePhase, initial: true) { _, phase in
                    switch phase {
                    case .active: store.appBecameActive()
                    case .background: store.appLeftForeground()
                    default: break
                    }
                }
                // Nur solange die App vorne ist; beim Verlassen endet die Schleife.
                .task(id: scenePhase == .active) {
                    guard scenePhase == .active else { return }
                    await store.keepFlushingWhileWaiting(isListOpen: { navigation.isListOpen })
                }
        }
        // Bild der App für Dock und Wiederöffnen. Nach einer Stunde ohne Bedienung
        // bittet die Uhr um die Grundansicht: dann auch von Listen zur Startseite.
        .backgroundTask(.snapshot) { data in
            let restored = await navigation.prepareSnapshot(reason: data.reason)
            return SnapshotResponse(restoredDefaultState: restored)
        }
        .backgroundTask(.watchConnectivity) {
            // Gibt der Sitzung Zeit, die wartenden Antworten zu übergeben.
            for _ in 0..<100 where WCSession.default.hasContentPending {
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
}
