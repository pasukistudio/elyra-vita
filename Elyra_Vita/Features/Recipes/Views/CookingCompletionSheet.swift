import SwiftUI

struct CookingCompletionSheet: View {
    @Environment(\.dismiss) private var dismiss
    let defaultServings: Int
    /// Schon als gegessen eingetragene gescannte Produkte: Sie sind in den Portionen nicht enthalten.
    var loggedScanCount = 0
    /// Tag der Buchung, für den Titel.
    var day: Date = .now
    let onComplete: (Double) -> Void
    @State private var portionsText: String

    init(defaultServings: Int, loggedScanCount: Int = 0, day: Date = .now, onComplete: @escaping (Double) -> Void) {
        self.defaultServings = defaultServings
        self.loggedScanCount = loggedScanCount
        self.day = day
        self.onComplete = onComplete
        _portionsText = State(initialValue: "1")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Kochen abschließen") {
                    Text("Wie viele Portionen hast du gegessen?")
                    TextField("Portionen", text: $portionsText)
                        .keyboardType(.decimalPad)
                    Text("Das Rezept ist für \(defaultServings) Portion(en) angelegt.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if loggedScanCount > 0 {
                        Text("Achtung: \(loggedScanCount) gescannte(s) Produkt(e) hast du schon als gegessen eingetragen. Zählen sie zu den Portionen, buchst du sie doppelt.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle(BookingDayTitle.title("Fertig", for: day))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") {
                        let portions = NutritionNumberParser.parse(portionsText) ?? 1
                        onComplete(max(portions, 0.1))
                        dismiss()
                    }
                }
            }
        }
    }
}
