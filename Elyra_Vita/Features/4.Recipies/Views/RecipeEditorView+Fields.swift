import SwiftUI

extension RecipeEditorView {
    var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && ingredients.contains { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            && steps.contains { !$0.instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Pflichtangaben, die zum Speichern noch fehlen (für den Hinweis oben im Formular).
    var missingRequirements: [String] {
        var missing: [String] = []
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { missing.append("Titel") }
        if !ingredients.contains(where: { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            missing.append("Zutat")
        }
        if !steps.contains(where: { !$0.instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            missing.append("Schritt")
        }
        return missing
    }

    var errorPresented: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: {
            if !$0 {
                errorMessage = nil
            }
        })
    }

    func stepRow(step: Binding<StepDraft>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Text(String(step.wrappedValue.position + 1))
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .frame(width: 24)
                TextField("Zubereitungsschritt", text: step.instruction, axis: .vertical)
            }
            Stepper(
                step.wrappedValue.durationSeconds == 0
                    ? "Kein Schritt-Timer"
                    : "Schritt-Timer: \(step.wrappedValue.durationSeconds / 60) Min.",
                value: Binding(
                    get: { step.wrappedValue.durationSeconds / 60 },
                    set: { step.wrappedValue.durationSeconds = max(0, $0 * 60) }
                ),
                in: 0 ... 180
            )
            .font(.caption)
        }
    }

    func nutrientTextField(_ title: String, text: Binding<String>, unit: String) -> some View {
        // Die Beschriftung bleibt stehen, auch wenn ein Wert drinsteht.
        HStack {
            Text(title)
            Spacer()
            TextField("0", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 110)
                .accessibilityLabel(title)
            Text(unit)
                .foregroundStyle(.secondary)
        }
    }
}
