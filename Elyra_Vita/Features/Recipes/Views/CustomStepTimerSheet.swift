import SwiftUI

struct CustomStepTimerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onStart: (Int) -> Void
    @State private var minutes = "5"

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Minuten") {
                        TextField("Anzahl", text: $minutes)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .accessibilityLabel("Minuten")
                    }
                } footer: {
                    Text("Wenn die Zeit um ist, bekommst du eine Mitteilung.")
                }
                .listRowBackground(VitaPalette.card)
            }
            .vitaList()
            .navigationTitle("Timer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Starten") {
                        let value = Int(minutes) ?? 0
                        guard value > 0 else { return }
                        onStart(value * 60)
                        dismiss()
                    }
                    .disabled((Int(minutes) ?? 0) <= 0)
                }
            }
        }
        .vitaSheet([.medium])
    }
}
