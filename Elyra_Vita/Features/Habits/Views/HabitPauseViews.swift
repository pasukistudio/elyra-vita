import SwiftData
import SwiftUI

// MARK: - Felder einer Pause

/// Von, „Enddatum“ und Bis einer Pause; gemeinsam für das Bearbeiten-Blatt
/// und „Alle pausieren“.
struct HabitPauseFields: View {
    @Binding var start: Date
    @Binding var hasEnd: Bool
    @Binding var end: Date
    /// Frühester wählbarer Beginn (bis 14 Tage zurück oder Beginn einer laufenden Pause).
    let earliestStart: Date

    var body: some View {
        DatePicker("Von", selection: $start, in: earliestStart..., displayedComponents: .date)
            .accessibilityIdentifier("habit.pause.start")
        Toggle("Enddatum", isOn: $hasEnd.animation(.snappy))
            .accessibilityIdentifier("habit.pause.hasEnd")
        if hasEnd {
            DatePicker("Bis", selection: $end, in: start..., displayedComponents: .date)
                .accessibilityIdentifier("habit.pause.end")
        }
    }

    /// Die gewählte Pause als ganze Tage.
    static func pause(start: Date, hasEnd: Bool, end: Date, calendar: Calendar = .current) -> HabitPause {
        let first = calendar.startOfDay(for: start)
        return HabitPause(start: first, end: hasEnd ? max(first, calendar.startOfDay(for: end)) : nil)
    }

    /// Erklärt, was eine Pause bewirkt.
    static let explanation = "Pausierte Tage zählen weder als erledigt noch als verpasst, deine Serie läuft danach weiter. Es gibt keine Erinnerungen. Abhaken kannst du trotzdem."
}

// MARK: - Alle pausieren

/// Blatt „Alle pausieren“: legt dieselbe Pause bei allen aktiven Gewohnheiten
/// an, z. B. für den Urlaub. Bestehende Pausen bleiben und werden zusammengelegt.
struct HabitPauseAllView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    let habits: [Habit]
    @State private var start = Calendar.current.startOfDay(for: .now)
    @State private var hasEnd = true
    @State private var end = Calendar.current.date(byAdding: .day, value: 13, to: Calendar.current.startOfDay(for: .now)) ?? .now
    @State private var saveErrorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HabitPauseFields(start: $start, hasEnd: $hasEnd, end: $end, earliestStart: Habit.earliestPauseStart())
                } header: {
                    Text("Zeitraum")
                } footer: {
                    Text(hasEnd
                        ? "Gilt für alle \(habits.count) Gewohnheiten. \(HabitPauseFields.explanation)"
                        : "Gilt für alle \(habits.count) Gewohnheiten, bis du die Pause beendest. \(HabitPauseFields.explanation)")
                }
                .listRowBackground(VitaPalette.card)
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Alle pausieren")
            .navigationBarTitleDisplayMode(.inline)
            .vitaGuardsUnsavedChanges(tracking: [AnyHashable(start), AnyHashable(hasEnd), AnyHashable(end)]) {
                dismiss()
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Pausieren", action: save)
                        .disabled(habits.isEmpty)
                        .accessibilityIdentifier("habit.pauseAll.save")
                }
            }
            .onChange(of: start) { _, newValue in
                if end < newValue { end = newValue }
            }
            .vitaMessageAlert("Speichern fehlgeschlagen", message: $saveErrorMessage, fallback: "Die Pause konnte nicht gespeichert werden.")
        }
    }

    private func save() {
        let pause = HabitPauseFields.pause(start: start, hasEnd: hasEnd, end: end)
        for habit in habits where !habit.isArchived {
            habit.addPause(pause)
        }
        if PersistenceErrorReporter.save(modelContext, operation: "Alle Gewohnheiten pausieren", onError: { saveErrorMessage = $0 }) {
            dismiss()
        }
    }
}
