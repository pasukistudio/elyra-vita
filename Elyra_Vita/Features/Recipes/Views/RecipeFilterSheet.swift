import SwiftUI

/// Filter für die Rezepte-Liste. Änderungen wirken sofort auf die Liste;
/// unten steht, wie viele Rezepte passen.
struct RecipeFilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var filter: RecipeDetailFilter
    /// Trefferzahl für einen Filterstand (Suche und Buch bleiben, wie sie sind).
    let matchingCount: (RecipeDetailFilter) -> Int

    private static let minuteOptions = [15, 30, 45, 60, 90]
    private static let calorieOptions = [300, 500, 700]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Zum Beispiel: Nudeln, Erbsen", text: $filter.ingredientText)
                        .submitLabel(.done)
                        .accessibilityIdentifier("recipeFilter.ingredients")
                    Picker("Übereinstimmung", selection: $filter.matchAllIngredients) {
                        Text("Eine der Zutaten").tag(false)
                        Text("Alle Zutaten").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .disabled(filter.ingredientTerms.count < 2)
                } header: {
                    Text("Gewünschte Zutaten")
                } footer: {
                    Text("Mehrere Zutaten mit Komma trennen.")
                }

                Section {
                    Picker(selection: $filter.maximumMinutes) {
                        Text("Beliebig").tag(Int?.none)
                        ForEach(Self.minuteOptions, id: \.self) { minutes in
                            Text("Bis \(minutes) Min.").tag(Int?.some(minutes))
                        }
                    } label: {
                        Label("Zubereitungszeit", systemImage: "clock")
                    }
                    Picker(selection: $filter.maximumCalories) {
                        Text("Beliebig").tag(Int?.none)
                        ForEach(Self.calorieOptions, id: \.self) { calories in
                            Text("Bis \(VitaFormat.kcal(calories))").tag(Int?.some(calories))
                        }
                    } label: {
                        Label("Kalorien pro Portion", systemImage: "flame")
                    }
                } header: {
                    Text("Zeit und Kalorien")
                } footer: {
                    Text("Rezepte ohne Zeit- oder Kalorienangabe werden bei diesen Filtern ausgeblendet.")
                }

                if filter.isActive {
                    Section {
                        Button("Alle Filter zurücksetzen", role: .destructive) {
                            withAnimation(.snappy) { filter.reset() }
                        }
                        .accessibilityIdentifier("recipeFilter.reset")
                    }
                }
            }
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                        .accessibilityIdentifier("recipeFilter.done")
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button { dismiss() } label: {
                    Text(resultTitle)
                        .frame(maxWidth: .infinity)
                        .contentTransition(.numericText())
                }
                .buttonStyle(.vitaProminent)
                .controlSize(.large)
                .padding(.horizontal, VitaSpacing.page)
                .padding(.bottom, VitaSpacing.small)
                .accessibilityIdentifier("recipeFilter.show")
            }
        }
        .presentationDetents([.medium, .large])
        .vitaSheetBackground()
    }

    private var resultTitle: String {
        let count = matchingCount(filter)
        return count == 1 ? "1 Rezept anzeigen" : "\(count) Rezepte anzeigen"
    }
}
