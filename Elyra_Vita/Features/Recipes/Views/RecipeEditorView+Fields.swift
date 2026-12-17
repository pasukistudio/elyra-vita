import SwiftUI

extension RecipeEditorView {
    var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && ingredients.contains { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            && steps.contains { !$0.instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Hat der Nutzer schon etwas eingetragen? Vorher bleibt der Hinweis oben weg,
    /// damit ein neues, leeres Rezept nicht gleich mahnt.
    var hasRecipeInput: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty
            || ingredients.contains { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
            || steps.contains { !$0.instruction.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// Pflichtangaben, die zum Speichern noch fehlen (für den Hinweis oben im Formular).
    var missingRequirements: [String] {
        var missing: [String] = []
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { missing.append("Name") }
        if !ingredients.contains(where: { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            missing.append("Zutat")
        }
        if !steps.contains(where: { !$0.instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            missing.append("Schritt")
        }
        return missing
    }

    /// `number`: die Stelle in der Liste, wie sie gespeichert wird. Die alte
    /// `position` stimmt nach dem Löschen eines Schritts nicht mehr.
    func stepRow(step: Binding<StepDraft>, number: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Text(String(number))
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

    func nutrientTextField(_ title: String, text: Binding<String>, unit: String, color: Color) -> some View {
        // Die Beschriftung bleibt stehen, auch wenn ein Wert drinsteht.
        HStack {
            Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(title)
            Spacer()
            TextField("0", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(maxWidth: 110)
                .accessibilityLabel(title)
            Text(unit)
                .foregroundStyle(.secondary)
        }
    }

    /// Menge, Einheit und Lebensmittel; die Eingabetaste springt ins nächste Feld
    /// und legt nach der letzten Zutat eine neue an.
    func ingredientRow(_ ingredient: Binding<IngredientDraft>) -> some View {
        let id = ingredient.wrappedValue.id
        return HStack(spacing: VitaSpacing.small) {
            TextField("Menge", text: ingredient.amount)
                .frame(width: 64)
                .monospacedDigit()
                .focused($focusedField, equals: .ingredientAmount(id))
                .submitLabel(.next)
                .onSubmit { focusedField = .ingredientUnit(id) }
            TextField("Einheit", text: ingredient.unit)
                .frame(width: 64)
                .focused($focusedField, equals: .ingredientUnit(id))
                .submitLabel(.next)
                .onSubmit { focusedField = .ingredientName(id) }
            TextField("Lebensmittel", text: ingredient.name)
                .focused($focusedField, equals: .ingredientName(id))
                .submitLabel(.next)
                .onSubmit { focusNextIngredient(after: id) }
        }
    }

    func addIngredient() {
        let draft = IngredientDraft()
        ingredients.append(draft)
        focusedField = .ingredientAmount(draft.id)
    }

    private func focusNextIngredient(after id: UUID) {
        guard let index = ingredients.firstIndex(where: { $0.id == id }) else { return }
        if index + 1 < ingredients.count {
            focusedField = .ingredientAmount(ingredients[index + 1].id)
        } else if !ingredients[index].name.trimmingCharacters(in: .whitespaces).isEmpty {
            addIngredient()
        } else {
            focusedField = nil
        }
    }
}
