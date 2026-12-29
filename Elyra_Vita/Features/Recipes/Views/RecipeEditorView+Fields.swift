import SwiftUI

extension RecipeEditorView {
    /// Nur der Name ist Pflicht; Zutaten und Schritte lassen sich nachtragen.
    var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Steht schon etwas da, das ein Import ersetzen würde?
    var hasRecipeInput: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty
            || ingredients.contains { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
            || steps.contains { !$0.instruction.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// `number`: die Stelle in der Liste, wie sie gespeichert wird. Die alte
    /// `position` stimmt nach dem Löschen eines Schritts nicht mehr.
    func stepRow(step: Binding<StepDraft>, number: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Text(String(number))
                    .font(.headline)
                    .foregroundStyle(VitaTone.food.text)
                    .frame(minWidth: 24)
                TextField("Was ist zu tun?", text: step.instruction, axis: .vertical)
            }
            Stepper(
                step.wrappedValue.durationSeconds == 0
                    ? "Ohne Timer"
                    : "Timer: \(step.wrappedValue.durationSeconds / 60) Min.",
                value: Binding(
                    get: { step.wrappedValue.durationSeconds / 60 },
                    set: { step.wrappedValue.durationSeconds = max(0, $0 * 60) }
                ),
                in: 0 ... 180
            )
            .font(.subheadline)
            .foregroundStyle(VitaPalette.quietText)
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

    /// Menge, Einheit und Zutat; die Eingabetaste springt ins nächste Feld und
    /// legt nach der letzten Zutat eine neue an. Bei sehr großer Schrift steht
    /// der Name in einer eigenen Zeile.
    func ingredientRow(_ ingredient: Binding<IngredientDraft>) -> some View {
        let id = ingredient.wrappedValue.id
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let layout = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: VitaSpacing.small))
            : AnyLayout(HStackLayout(spacing: VitaSpacing.small))
        return layout {
            HStack(spacing: VitaSpacing.small) {
                TextField("Menge", text: ingredient.amount)
                    .frame(width: isLarge ? nil : 64)
                    .monospacedDigit()
                    .focused($focusedField, equals: .ingredientAmount(id))
                    .submitLabel(.next)
                    .onSubmit { focusedField = .ingredientUnit(id) }
                TextField("Einheit", text: ingredient.unit)
                    .frame(width: isLarge ? nil : 64)
                    .focused($focusedField, equals: .ingredientUnit(id))
                    .submitLabel(.next)
                    .onSubmit { focusedField = .ingredientName(id) }
            }
            TextField("Zutat", text: ingredient.name)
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
