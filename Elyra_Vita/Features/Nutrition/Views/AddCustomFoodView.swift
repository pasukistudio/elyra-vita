import SwiftData
import SwiftUI

// MARK: - AddCustomFoodView

/// Erfasst ein persönliches Lebensmittel inklusive vollständiger Nährwerte.
struct AddCustomFoodView: View {
    // MARK: - Abhängigkeiten

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    // MARK: - Eingaben

    let foodToEdit: CustomFood?
    /// Barcode eines nicht gefundenen Produkts, der mit dem neuen Lebensmittel gespeichert wird.
    let initialBarcode: String?
    let onSaved: (NutritionFood) -> Void

    // MARK: - Zustand

    @State private var name = ""
    @State private var brand = ""
    @State private var unit = "g"
    @State private var pieceWeight = ""
    @State private var calories = ""
    @State private var protein = ""
    @State private var carbohydrates = ""
    @State private var fat = ""
    @State private var sugar = ""
    @State private var fiber = ""
    @State private var saturatedFat = ""
    @State private var salt = ""
    @State private var saveErrorMessage: String?
    /// Rückfrage, wenn beim Speichern die Kalorien fehlen.
    @State private var askingForCalories = false
    @FocusState private var focusedField: Field?

    private enum Field { case name, brand, pieceWeight, calories }

    init(
        foodToEdit: CustomFood? = nil,
        initialBarcode: String? = nil,
        // Name, Marke und Einheit eines bekannten Produkts ohne Nährwerte.
        prefill: IncompleteProduct? = nil,
        onSaved: @escaping (NutritionFood) -> Void = { _ in }
    ) {
        self.foodToEdit = foodToEdit
        self.initialBarcode = initialBarcode
        self.onSaved = onSaved
        _name = State(initialValue: foodToEdit?.name ?? prefill?.name ?? "")
        _brand = State(initialValue: foodToEdit?.brand ?? prefill?.brand ?? "")
        _unit = State(initialValue: foodToEdit?.unit ?? prefill?.unit ?? "g")
        _pieceWeight = State(
            initialValue: foodToEdit.map {
                $0.pieceWeight > 0 ? NutritionNumberParser.format($0.pieceWeight) : ""
            } ?? ""
        )
        _calories = State(
            initialValue: foodToEdit.map { NutritionNumberParser.format($0.caloriesPer100) } ?? ""
        )
        _protein = State(initialValue: foodToEdit.map { NutritionNumberParser.format($0.proteinPer100) } ?? "")
        _carbohydrates = State(
            initialValue: foodToEdit.map { NutritionNumberParser.format($0.carbohydratesPer100) } ?? ""
        )
        _fat = State(initialValue: foodToEdit.map { NutritionNumberParser.format($0.fatPer100) } ?? "")
        _sugar = State(initialValue: foodToEdit.map { NutritionNumberParser.format($0.sugarPer100) } ?? "")
        _fiber = State(initialValue: foodToEdit.map { NutritionNumberParser.format($0.fiberPer100) } ?? "")
        _saturatedFat = State(
            initialValue: foodToEdit.map { NutritionNumberParser.format($0.saturatedFatPer100) } ?? ""
        )
        _salt = State(initialValue: foodToEdit.map { NutritionNumberParser.format($0.saltPer100) } ?? "")
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            nutrientValues != nil &&
            pieceWeightIsValid
    }

    private var pieceWeightValue: Double? {
        let trimmedValue = pieceWeight.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedValue.isEmpty else { return nil }
        return parseNumber(trimmedValue)
    }

    private var pieceWeightIsValid: Bool {
        pieceWeight.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            (pieceWeightValue ?? -1) >= 0
    }

    private var nutrientValues: [Double]? {
        let values = [calories, protein, carbohydrates, fat, sugar, fiber, saturatedFat, salt]
            .map(parseNutrientNumber)
        guard values.allSatisfy({ $0.map { $0 >= 0 } ?? false }) else { return nil }
        return values.compactMap { $0 }
    }

    // MARK: - Ansicht

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if let barcode = initialBarcode, foodToEdit == nil {
                        Section {
                            HStack(spacing: VitaSpacing.medium) {
                                VitaIconTile(systemImage: "barcode", color: VitaPalette.calories)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Barcode \(barcode)")
                                        .font(.subheadline.weight(.semibold).monospacedDigit())
                                    Text("Wird mit diesem Lebensmittel gespeichert.")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }

                    Section {
                        TextField("Name", text: $name)
                            .focused($focusedField, equals: .name)
                            .submitLabel(.next)
                            .onSubmit { focusedField = .brand }
                        TextField("Marke (optional)", text: $brand)
                            .focused($focusedField, equals: .brand)
                            .submitLabel(.next)
                            .onSubmit { focusedField = .pieceWeight }
                        Picker("Basis", selection: $unit) {
                            Text("Gramm").tag("g")
                            Text("Milliliter").tag("ml")
                        }

                        HStack {
                            TextField("Gewicht pro Stück (optional)", text: $pieceWeight)
                                .keyboardType(.decimalPad)
                                .focused($focusedField, equals: .pieceWeight)
                            Text("g")
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("Beschreibung")
                    } footer: {
                        Text("Mit Gewicht pro Stück kann das Lebensmittel später auch als Stück erfasst werden.")
                    }

                    Section {
                        nutrientField("Kalorien", text: $calories, unit: "kcal", prompt: "z. B. 52")
                            .focused($focusedField, equals: .calories)
                        nutrientField("Eiweiß", text: $protein, unit: "g")
                        nutrientField("Kohlenhydrate", text: $carbohydrates, unit: "g")
                        nutrientField("Fett", text: $fat, unit: "g")
                        nutrientField("Zucker", text: $sugar, unit: "g")
                        nutrientField("Ballaststoffe", text: $fiber, unit: "g")
                        nutrientField("Gesättigte Fettsäuren", text: $saturatedFat, unit: "g")
                        nutrientField("Salz", text: $salt, unit: "g")
                    } header: {
                        Text("Nährwerte pro 100 \(unit)")
                    } footer: {
                        Text("Wichtig sind die Kalorien. Was du sonst leer lässt, zählt als 0.")
                    }
                }
                .listRowBackground(VitaPalette.card)
            }
            .vitaForm()
            .navigationTitle("Lebensmittel")
            .navigationBarTitleDisplayMode(.inline)
            .vitaGuardsUnsavedChanges(tracking: [name, brand, unit, pieceWeight, calories, protein, carbohydrates, fat, sugar, fiber, saturatedFat, salt]) { dismiss() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") {
                        if Self.isMissing(calories) {
                            askingForCalories = true
                        } else {
                            save()
                        }
                    }
                    .disabled(!canSave)
                }
            }
            .alert("Kalorien fehlen", isPresented: $askingForCalories) {
                Button("Kalorien eintragen", role: .cancel) { focusedField = .calories }
                Button("Mit 0 kcal speichern", action: save)
            } message: {
                Text("Ohne Angabe zählt „\(name.trimmingCharacters(in: .whitespacesAndNewlines))“ in deinem Tagebuch mit 0 kcal.")
            }
            .vitaMessageAlert("Lebensmittel konnte nicht gespeichert werden", message: $saveErrorMessage, fallback: "Unbekannter Speicherfehler.")
        }
    }

    // MARK: - Eingabefelder

    private func nutrientField(
        _ title: String, text: Binding<String>, unit: String, prompt: String = "0"
    ) -> some View {
        HStack {
            // Der Name hat Vorrang, damit z. B. „Gesättigte Fettsäuren“ nicht getrennt wird.
            Text(title)
                .layoutPriority(1)
            Spacer(minLength: VitaSpacing.small)
            TextField(prompt, text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(minWidth: 56, maxWidth: 110)
                .accessibilityLabel(title)
            Text(unit)
                .foregroundStyle(.secondary)
        }
    }

    /// Leer heißt „nicht angegeben“. Eine eingetippte 0 ist eine Angabe.
    static func isMissing(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func parseNumber(_ value: String) -> Double? {
        NutritionNumberParser.parse(value)
    }

    private func parseNutrientNumber(_ value: String) -> Double? {
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedValue.isEmpty else { return 0 }
        return parseNumber(trimmedValue)
    }

    // MARK: - Speichern

    private func save() {
        guard let values = nutrientValues,
              pieceWeightIsValid else { return }
        let customFood = foodToEdit ?? CustomFood(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            brand: brand,
            unit: unit,
            pieceWeight: pieceWeightValue,
            caloriesPer100: values[0],
            proteinPer100: values[1],
            carbohydratesPer100: values[2],
            fatPer100: values[3],
            sugarPer100: values[4],
            fiberPer100: values[5],
            saturatedFatPer100: values[6],
            saltPer100: values[7]
        )
        if foodToEdit == nil, let initialBarcode {
            customFood.barcode = initialBarcode
        }

        if foodToEdit != nil {
            customFood.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            customFood.brand = brand
            customFood.unit = unit
            customFood.pieceWeight = pieceWeightValue ?? 0
            customFood.caloriesPer100 = values[0]
            customFood.proteinPer100 = values[1]
            customFood.carbohydratesPer100 = values[2]
            customFood.fatPer100 = values[3]
            customFood.sugarPer100 = values[4]
            customFood.fiberPer100 = values[5]
            customFood.saturatedFatPer100 = values[6]
            customFood.saltPer100 = values[7]
            customFood.updatedAt = .now
        } else {
            modelContext.insert(customFood)
        }

        do {
            let food = customFood.nutritionFood
            let foodID = food.id
            let favorites = try modelContext.fetch(
                FetchDescriptor<FavoriteFood>(predicate: #Predicate { $0.id == foodID })
            )
            favorites.forEach { $0.update(from: food) }
            try modelContext.save()
            onSaved(customFood.nutritionFood)
            dismiss()
        } catch {
            if foodToEdit == nil {
                modelContext.delete(customFood)
            } else {
                modelContext.rollback()
            }
            saveErrorMessage = error.localizedDescription
        }
    }
}

#Preview {
    AddCustomFoodView { _ in }
        .modelContainer(for: [CustomFood.self], inMemory: true)
}
