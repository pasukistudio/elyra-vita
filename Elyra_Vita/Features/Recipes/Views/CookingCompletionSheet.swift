import SwiftUI

/// Nach dem Kochen: Wie viele Portionen hast du gegessen? Wer nichts gegessen
/// hat, schließt ohne Eintrag ab.
struct CookingCompletionSheet: View {
    @Environment(\.dismiss) private var dismiss
    let cookedServings: Int
    /// Schon als gegessen eingetragene gescannte Produkte: Sie sind in den Portionen nicht enthalten.
    var loggedScanCount = 0
    /// Tag der Buchung, für den Titel.
    var day: Date = .now
    let onComplete: (Double) -> Void
    @State private var portionsText = "1"
    /// Verhindert doppeltes Buchen bei schnellem, mehrfachem Tippen.
    @State private var didComplete = false

    private static let quickPortions = [0.5, 1, 1.5, 2]

    /// Eingetippte Portionen; nil, wenn dort keine Zahl steht. 0 heißt: nichts
    /// gegessen, und wird nicht heimlich zu einer Portion.
    nonisolated static func portions(from text: String) -> Double? {
        guard let value = NutritionNumberParser.parse(text), value.isFinite, value >= 0 else { return nil }
        return value
    }

    var body: some View {
        let portions = Self.portions(from: portionsText)
        NavigationStack {
            Form {
                Section {
                    VitaFlowLayout {
                        ForEach(Self.quickPortions, id: \.self) { value in
                            Button { portionsText = VitaFormat.decimal(value, upTo: 1) } label: {
                                VitaChip(title: VitaFormat.decimal(value, upTo: 1), isSelected: portions == value)
                                    .frame(minHeight: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(VitaFormat.decimal(value, upTo: 1)) Portionen")
                            .accessibilityAddTraits(portions == value ? .isSelected : [])
                        }
                    }
                    LabeledContent("Portionen") {
                        TextField("Anzahl", text: $portionsText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .accessibilityLabel("Portionen")
                            .accessibilityIdentifier("cookingCompletion.portions")
                    }
                } header: {
                    Text("Wie viel hast du gegessen?")
                } footer: {
                    VStack(alignment: .leading, spacing: VitaSpacing.xSmall) {
                        Text("Gekocht für \(RecipeText.servings(cookedServings)).")
                        if loggedScanCount > 0 {
                            Text(scanWarning).foregroundStyle(VitaTone.amber.text)
                        }
                    }
                }
                .listRowBackground(VitaPalette.card)

                Section {
                    Button("Ohne Eintrag beenden") { complete(0) }
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .accessibilityHint("Beendet das Kochen und trägt keine Mahlzeit ein")
                        .accessibilityIdentifier("cookingCompletion.skip")
                }
                .listRowBackground(VitaPalette.card)
            }
            .vitaList()
            .navigationTitle(BookingDayTitle.title("Fertig gekocht", for: day))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(portions == 0 ? "Beenden" : "Eintragen") {
                        if let portions { complete(portions) }
                    }
                    .disabled(portions == nil || didComplete)
                    .accessibilityIdentifier("cookingCompletion.confirm")
                }
            }
        }
        .vitaSheet([.medium, .large])
    }

    private var scanWarning: String {
        loggedScanCount == 1
            ? "Ein gescanntes Produkt hast du schon als gegessen eingetragen. Gehört es zu den Portionen, zählt es doppelt."
            : "\(loggedScanCount) gescannte Produkte hast du schon als gegessen eingetragen. "
            + "Gehören sie zu den Portionen, zählen sie doppelt."
    }

    private func complete(_ portions: Double) {
        guard !didComplete else { return }
        didComplete = true
        onComplete(portions)
        dismiss()
    }
}
