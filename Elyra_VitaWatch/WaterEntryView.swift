import SwiftUI

/// Wasser trinken: Schnellwahl mit festen Gläsern (ein Tipp bucht), „Andere Menge"
/// öffnet die Digital Crown (50–1000 ml). Danach „Wartet aufs iPhone", dann Haken.
struct WaterEntryView: View {
    @Environment(WatchWeightStore.self) private var weightStore
    /// Rohwert der Crown: läuft stufenlos (251, 252 …), daher nie direkt anzeigen oder buchen.
    @State private var crownValue = Double(WatchWaterRequest.defaultAmount)
    @State private var showsConfirmation = false
    @State private var showsCustomAmount = false
    private static let presets: [(name: String, symbol: String, milliliters: Int)] = [
        ("Kleines Glas", "cup.and.saucer.fill", 150),
        ("Glas", "waterbottle.fill", 250),
        ("Großes Glas", "waterbottle.fill", 350),
        ("Flasche", "waterbottle.fill", 500)
    ]
    @FocusState private var crownFocused: Bool

    /// Auf die nächste Stufe (50 ml) gerundet und auf den erlaubten Bereich begrenzt.
    private var amount: Int {
        let step = Double(WatchWaterRequest.step)
        let snapped = Int((crownValue / step).rounded() * step)
        let range = WatchWaterRequest.allowedRange
        return min(max(snapped, range.lowerBound), range.upperBound)
    }

    private var store: WatchWaterStore { weightStore.water }
    private static let locale = Locale(identifier: "de_DE")

    var body: some View {
        VStack(spacing: 4) {
            if showsConfirmation {
                statusView
            } else if showsCustomAmount {
                entryView
            } else {
                presetList
            }
        }
        .navigationTitle("Wasser")
    }

    // MARK: - Schnellwahl

    private var presetList: some View {
        List {
            ForEach(Self.presets, id: \.milliliters) { preset in
                Button {
                    store.save(milliliters: preset.milliliters)
                    showsConfirmation = true
                } label: {
                    HStack {
                        Image(systemName: preset.symbol)
                            .foregroundStyle(.cyan)
                            .frame(width: 24)
                        Text(preset.name)
                        Spacer(minLength: 4)
                        Text("\(preset.milliliters) ml")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Button {
                showsCustomAmount = true
            } label: {
                Label("Andere Menge", systemImage: "digitalcrown.horizontal.arrow.clockwise")
            }
            Text("Heute \(store.todayMilliliters.formatted(.number.locale(Self.locale))) ml")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .listRowBackground(Color.clear)
        }
    }

    // MARK: - Andere Menge (Crown)

    private var entryView: some View {
        VStack(spacing: 6) {
            Button {
                store.save(milliliters: amount)
                showsConfirmation = true
            } label: {
                VStack(spacing: 0) {
                    Text(amount, format: .number.locale(Self.locale))
                        .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    Text("ml trinken")
                        .font(.footnote)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(.cyan)
            .focusable()
            .focused($crownFocused)
            .digitalCrownRotation(
                $crownValue,
                from: Double(WatchWaterRequest.allowedRange.lowerBound),
                through: Double(WatchWaterRequest.allowedRange.upperBound),
                by: Double(WatchWaterRequest.step),
                sensitivity: .medium,
                isContinuous: false,
                isHapticFeedbackEnabled: true
            )
            .onAppear { crownFocused = true }

            Text("Heute \(store.todayMilliliters.formatted(.number.locale(Self.locale))) ml")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text("Crown drehen")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    // MARK: - Rückmeldung

    private var statusView: some View {
        VStack(spacing: 8) {
            if store.showsRejection {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.orange)
                Text("Nicht übernommen")
                    .font(.headline)
                Button("Zurück") { close() }
            } else if store.lastSavedConfirmed {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(.green)
                Text("Gespeichert")
                    .font(.headline)
                    .task {
                        try? await Task.sleep(for: .seconds(2))
                        close()
                    }
            } else {
                ProgressView()
                Text("Wartet aufs iPhone")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("Geht raus, sobald das iPhone da ist.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Neue Menge") { close() }
                    .controlSize(.small)
            }
        }
    }

    private func close() {
        showsConfirmation = false
        showsCustomAmount = false
        crownValue = Double(WatchWaterRequest.defaultAmount)
    }
}
