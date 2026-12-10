import SwiftUI

@main
struct Elyra_VitaWatchApp: App {
    @State private var store = WatchWeightStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WeightEntryView()
                .environment(store)
                .task { store.start() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { store.flush() }
                }
        }
    }
}
