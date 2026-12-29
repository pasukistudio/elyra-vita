import SwiftUI

/// Fragt vor dem Eintragen, wie viele Portionen eines Rezepts gegessen wurden.
struct RecipePortionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let recipeTitle: String
    var caloriesPerServing: Double = 0
    /// Tag, auf den gebucht wird; steht im Titel, wenn er nicht heute ist.
    var day: Date = .now
    let onConfirm: (Double) -> Void
    @State private var portions = 1.0
    /// Verhindert doppeltes Buchen bei schnellem, mehrfachem Tippen.
    @State private var didConfirm = false

    private static let quickPortions = [0.5, 1, 1.5, 2]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VitaFlowLayout {
                        ForEach(Self.quickPortions, id: \.self) { value in
                            Button {
                                withAnimation(.snappy) { portions = value }
                            } label: {
                                VitaChip(title: Self.format(value), isSelected: portions == value)
                                    .frame(minHeight: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(Self.format(value)) Portionen")
                            .accessibilityAddTraits(portions == value ? .isSelected : [])
                        }
                    }
                    Stepper(value: $portions, in: 0.5 ... 20, step: 0.5) {
                        Text("Portionen: \(Self.format(portions))")
                            .monospacedDigit()
                    }
                    .accessibilityIdentifier("recipePortions.stepper")
                    if caloriesPerServing > 0 {
                        LabeledContent("Kalorien", value: VitaFormat.kcal(caloriesPerServing * portions))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                } header: {
                    Text(recipeTitle)
                } footer: {
                    Text("Die Nährwerte werden für die gewählte Portionenzahl gebucht.")
                }
                .listRowBackground(VitaPalette.card)
            }
            .vitaList()
            .navigationTitle(BookingDayTitle.title("Gegessen", for: day))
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
                    .accessibilityIdentifier("recipePortions.confirm")
                }
            }
        }
        .vitaSheet([.medium, .large])
    }

    private static func format(_ value: Double) -> String {
        VitaFormat.decimal(value, upTo: 1)
    }
}
