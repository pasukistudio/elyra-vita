import SwiftUI

/// Kleine Zeile „Stand: HH:mm": wann die Uhr zuletzt etwas vom iPhone bekam.
struct WatchStandLabel: View {
    @Environment(WatchWeightStore.self) private var store

    var body: some View {
        Text(WatchStand.text(store.lastReceivedAt))
            .font(.caption2)
            .foregroundStyle(VitaPalette.quietText)
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .accessibilityLabel(WatchStand.text(store.lastReceivedAt))
    }
}
