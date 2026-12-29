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
        ScrollView {
            VStack(spacing: 8) {
                todayCard
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                    ForEach(presets, id: \.self) { milliliters in
                        Button("\(VitaFormat.number(milliliters)) ml") {
                            store.save(milliliters: milliliters)
                            showsConfirmation = true
                        }
                        .buttonStyle(.watch(.tone(.water)))
                        .accessibilityLabel("\(VitaFormat.number(milliliters)) Milliliter trinken")
                    }
                }
                Button("Andere Menge") { showsCustomAmount = true }
                    .buttonStyle(.watch(.tone(.water)))
                WatchStandLabel()
            }
        }
    }

    /// Stand und Ziel zuerst, wie auf der Karte „Wasser“ des iPhones.
    private var todayCard: some View {
        let total = store.todayMilliliters
        let goal = store.goalMilliliters.flatMap { $0 > 0 ? $0 : nil }
        let isUnknown = store.state == nil && total == 0
        return WatchHeaderCard {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    if isUnknown {
                        Text("Noch nicht geladen").font(.headline)
                        Text("Eintragen geht trotzdem.")
                            .font(.footnote)
                            .foregroundStyle(VitaPalette.quietText)
                    } else {
                        let amount = Text("\(VitaFormat.number(total)) ml")
                            .font(.title2.bold().monospacedDigit())
                            .contentTransition(.numericText(value: Double(total)))
                        let target = Text(goal.map { "von \(VitaFormat.number($0))" } ?? "heute")
                            .font(.footnote)
                            .foregroundStyle(VitaPalette.quietText)
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) { amount; target }
                            VStack(alignment: .leading, spacing: 0) { amount; target }
                        }
                    }
                }
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                if let goal {
                    WatchSegmentBar(
                        segments: 10, filled: min(10, Double(total) / Double(goal) * 10), tone: .water
                    )
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Andere Menge (Crown)

    private var entryView: some View {
        VStack(spacing: 8) {
            WatchAmountCard(
                value: VitaFormat.number(amount), unit: "ml",
                detail: "Heute \(VitaFormat.number(store.todayMilliliters)) ml", tone: .water
            )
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

            Button("Eintragen") {
                store.save(milliliters: amount)
                showsConfirmation = true
            }
            .buttonStyle(.watch(.main(.water)))
            WatchCrownHint()
        }
        .watchEntryPage()
    }

    // MARK: - Rückmeldung

    private var statusView: some View {
        WatchEntryStatusView(
            feedback: store.feedback,
            againTitle: "Neue Menge",
            // Etwas länger stehen lassen, damit „Rückgängig“ erreichbar bleibt.
            confirmationSeconds: 5,
            undo: {
                store.undoLastSaved()
                close()
            },
            close: close
        )
    }

    private func close() {
        showsConfirmation = false
        showsCustomAmount = false
        crownValue = Double(WatchWaterRequest.defaultAmount / WatchWaterRequest.step)
    }
}
