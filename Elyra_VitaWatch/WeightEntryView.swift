import SwiftUI

/// Gewicht mit der Digital Crown wählen und speichern. Danach zeigt die Uhr
/// „wartet aufs iPhone", dann einen Haken.
struct WeightEntryView: View {
    @Environment(WatchWeightStore.self) private var store
    @State private var kilograms: Double = 70
    @State private var didSetStart = false
    @State private var showsConfirmation = false
    @FocusState private var crownFocused: Bool

    var body: some View {
        VStack(spacing: 4) {
            if showsConfirmation {
                statusView
            } else {
                entryView
            }
        }
        .navigationTitle("Gewicht")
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
        VStack(spacing: 8) {
            WatchAmountCard(
                value: kilograms.formatted(.number.precision(.fractionLength(1)).locale(VitaFormat.locale)),
                unit: "kg", detail: lastValueText, tone: .weight
            )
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

            Button("Speichern") {
                store.save(kilograms: kilograms)
                showsConfirmation = true
            }
            .buttonStyle(.watch(.main(.weight)))
            WatchCrownHint()
        }
        .watchEntryPage()
    }

    private var lastValueText: String {
        // Ohne Stand ist die Zahl oben nur ein Startwert.
        guard let last = store.state.kilograms else { return "Noch kein Gewicht" }
        let value = "Zuletzt \(VitaFormat.decimal(last)) kg"
        guard let date = store.state.date else { return value }
        return "\(value) · \(date.formatted(.dateTime.day().month(.abbreviated).locale(VitaFormat.locale)))"
    }

    // MARK: - Rückmeldung

    private var statusView: some View {
        WatchEntryStatusView(
            feedback: store.feedback, againTitle: "Neuer Wert", confirmationSeconds: 2, close: close
        )
    }

    private func close() {
        showsConfirmation = false
        didChange = false
        kilograms = store.startValue
    }
}
