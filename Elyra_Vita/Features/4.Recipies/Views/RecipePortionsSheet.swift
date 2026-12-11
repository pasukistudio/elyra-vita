import SwiftUI

/// Fragt vor dem Eintragen, wie viele Portionen eines Rezepts gegessen wurden.
struct RecipePortionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let recipeTitle: String
    let onConfirm: (Double) -> Void
    @State private var portions = 1.0
    /// Verhindert doppeltes Buchen bei schnellem, mehrfachem Tippen.
    @State private var didConfirm = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: $portions, in: 0.5 ... 20, step: 0.5) {
                        Text("Portionen: \(portions.formatted(.number.precision(.fractionLength(0 ... 1))))")
                    }
                } header: {
                    Text(recipeTitle)
                } footer: {
                    Text("Die Nährwerte werden für die gewählte Portionenzahl gebucht.")
                }
            }
            .navigationTitle("Gegessen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Eintragen") {
                        guard !didConfirm else { return }
                        didConfirm = true
                        onConfirm(portions)
                        dismiss()
                    }
                    .disabled(didConfirm)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
