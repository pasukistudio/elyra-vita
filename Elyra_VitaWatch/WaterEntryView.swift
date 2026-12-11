import SwiftUI

/// Wasser trinken: ein Tipp bucht 250 ml, mit der Digital Crown wählst du
/// eine andere Menge (50–1000 ml). Danach „Wartet aufs iPhone", dann Haken.
struct WaterEntryView: View {
    @Environment(WatchWeightStore.self) private var weightStore
    /// Rohwert der Crown: läuft stufenlos (251, 252 …), daher nie direkt anzeigen oder buchen.
    @State private var crownValue = Double(WatchWaterRequest.defaultAmount)
    @State private var showsConfirmation = false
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
            } else {
                entryView
            }
        }
        .navigationTitle("Wasser")
    }

    // MARK: - Eingabe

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
            Text("Crown: andere Menge")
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
        crownValue = Double(WatchWaterRequest.defaultAmount)
    }
}
