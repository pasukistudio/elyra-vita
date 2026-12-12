import SwiftUI

/// Wasser trinken: Schnellwahl mit festen Gläsern (ein Tipp bucht), „Andere Menge"
/// öffnet die Digital Crown (50–1000 ml). Danach „Wartet aufs iPhone", dann Haken.
struct WaterEntryView: View {
    @Environment(WatchWeightStore.self) private var weightStore
    /// Crown in Stufen (1 Stufe = 50 ml), nicht in Millilitern: so reicht eine
    /// kleine Drehung für einen Schritt. Der Rohwert läuft stufenlos.
    @State private var crownValue = Double(WatchWaterRequest.defaultAmount / WatchWaterRequest.step)
    @State private var showsConfirmation = false
    @State private var showsCustomAmount = false
    /// Favoriten vom iPhone, sonst die Standardmengen.
    private var presets: [Int] {
        guard let favorites = store.state?.favorites, !favorites.isEmpty else { return WaterFavorites.defaults }
        return favorites
    }
    @FocusState private var crownFocused: Bool

    private static let stepRange: ClosedRange<Double> = {
        let range = WatchWaterRequest.allowedRange
        return Double(range.lowerBound / WatchWaterRequest.step)...Double(range.upperBound / WatchWaterRequest.step)
    }()

    /// Auf die nächste Stufe gerundet, in Millilitern.
    private var amount: Int {
        Int(crownValue.rounded()) * WatchWaterRequest.step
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
            ForEach(presets, id: \.self) { milliliters in
                Button {
                    store.save(milliliters: milliliters)
                    showsConfirmation = true
                } label: {
                    Label {
                        Text("\(milliliters.formatted(.number.locale(Self.locale))) ml")
                    } icon: {
                        Image(systemName: "drop.fill").foregroundStyle(VitaPalette.water)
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
            WatchStandLabel()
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
                // Schwarz auf Cyan: Weiß wäre zu schwach.
                .foregroundStyle(.black)
            }
            .buttonStyle(.borderedProminent)
            .tint(VitaPalette.water)
            .focusable()
            .focused($crownFocused)
            .digitalCrownRotation(
                $crownValue,
                from: Self.stepRange.lowerBound,
                through: Self.stepRange.upperBound,
                by: 1,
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
                    .foregroundStyle(Color.accentColor)
                Text("Gespeichert")
                    .font(.headline)
                Button("Rückgängig") {
                    store.undoLastSaved()
                    close()
                }
                .controlSize(.small)
                .task {
                    // Etwas länger stehen lassen, damit „Rückgängig" erreichbar bleibt.
                    try? await Task.sleep(for: .seconds(5))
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
                VStack(spacing: 4) {
                    Button("Rückgängig") {
                        store.undoLastSaved()
                        close()
                    }
                    Button("Neue Menge") { close() }
                }
                .controlSize(.small)
            }
        }
    }

    private func close() {
        showsConfirmation = false
        showsCustomAmount = false
        crownValue = Double(WatchWaterRequest.defaultAmount / WatchWaterRequest.step)
    }
}
