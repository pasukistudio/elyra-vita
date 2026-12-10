import SwiftUI

@main
struct Elyra_VitaWatchApp: App {
    @State private var store = WatchWeightStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchHomeView()
                .environment(store)
                .task { store.start() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { store.flush() }
                }
        }
    }
}
