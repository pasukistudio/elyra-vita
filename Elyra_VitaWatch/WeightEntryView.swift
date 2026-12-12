import SwiftUI

/// Gewicht mit der Digital Crown wählen und speichern. Danach zeigt die Uhr
/// „wartet aufs iPhone", dann einen Haken.
struct WeightEntryView: View {
    @Environment(WatchWeightStore.self) private var store
    @State private var kilograms: Double = 70
    @State private var didSetStart = false
    @State private var showsConfirmation = false
    @FocusState private var crownFocused: Bool

    private static let locale = Locale(identifier: "de_DE")

    var body: some View {
        VStack(spacing: 4) {
            if showsConfirmation {
                statusView
            } else {
                entryView
            }
        }
        .onAppear {
            if !didSetStart {
                kilograms = store.startValue
                didSetStart = true
            }
        }
        .onChange(of: store.startValue) { _, value in
            // Der erste Stand vom iPhone kann nach dem Start eintreffen.
            if !showsConfirmation, !didChange { kilograms = value }
        }
    }

    @State private var didChange = false

    // MARK: - Eingabe

    private var entryView: some View {
        VStack(spacing: 6) {
            Text("Gewicht")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(kilograms, format: .number.precision(.fractionLength(1)).locale(Self.locale))
                    .font(.system(size: 44, weight: .semibold, design: .rounded).monospacedDigit())
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                Text("kg")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
            .focusable()
            .focused($crownFocused)
            .digitalCrownRotation(
                $kilograms,
                from: WatchWeightRequest.allowedRange.lowerBound,
                through: WatchWeightRequest.allowedRange.upperBound,
                by: WatchWeightRequest.step,
                sensitivity: .medium,
                isContinuous: false,
                isHapticFeedbackEnabled: true
            )
            .onChange(of: kilograms) { didChange = true }
            .onAppear { crownFocused = true }

            lastValueLine

            Button {
                store.save(kilograms: kilograms)
                showsConfirmation = true
            } label: {
                // Schwarz auf Lila: Weiß wäre zu schwach.
                Text("Speichern")
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(.black)
            }
            .buttonStyle(.borderedProminent)
            .tint(VitaPalette.weight)
            .controlSize(.small)
        }
    }

    @ViewBuilder
    private var lastValueLine: some View {
        if let last = store.state.kilograms {
            let value = last.formatted(.number.precision(.fractionLength(1)).locale(Self.locale))
            if let date = store.state.date {
                Text("Zuletzt \(value) kg · \(date.formatted(.dateTime.day().month(.abbreviated).locale(Self.locale)))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else {
                Text("Zuletzt \(value) kg")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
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
                Button("Neuer Wert") { close() }
                    .controlSize(.small)
            }
        }
    }

    private func close() {
        showsConfirmation = false
        didChange = false
        kilograms = store.startValue
    }
}
