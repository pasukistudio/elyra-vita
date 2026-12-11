import SwiftData
import SwiftUI

// MARK: - FavoriteQuickAddView

/// Kompakte Mengenerfassung für ein favorisiertes Lebensmittel.
struct FavoriteQuickAddView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Query private var favoriteFoods: [FavoriteFood]

    let selectedDate: Date
    let accentColor: Color
    let food: NutritionFood

    @State private var amountText: String
    @State private var pieceWeightText: String
    @State private var selectedUnit: String
    @State private var selectedMealType: NutritionMealType = .suggested()
    @State private var errorMessage: String?

    init(selectedDate: Date, accentColor: Color, food: NutritionFood) {
        self.selectedDate = selectedDate
        self.accentColor = accentColor
        self.food = food
        _pieceWeightText = State(
            initialValue: food.pieceWeight.map {
                $0.formatted(.number.precision(.fractionLength(0 ... 2)))
            } ?? ""
        )
        _selectedUnit = State(initialValue: food.inputUnit)
        _amountText = State(
            initialValue: food.defaultAmount.formatted(.number.precision(.fractionLength(0)))
        )
    }

    private var amount: Double? {
        NutritionNumberParser.parse(amountText)
    }

    private var pieceWeight: Double? {
        guard let value = NutritionNumberParser.parse(pieceWeightText),
              value > 0,
              value.isFinite
        else {
            return nil
        }
        return value
    }

    /// NutritionFood stores values per 100 g/ml. Older favorites may still
    /// contain `piece` as their base unit, which is normalized for input.
    private var baseUnit: String {
        food.inputUnit
    }

    /// Wechselt der Nutzer die Einheit im Menü, beginnt die Menge neu. Die
    /// Mengenknöpfe setzen Einheit und Menge selbst und nutzen `selectedUnit` direkt.
    private var unitSelection: Binding<String> {
        Binding(
            get: { selectedUnit },
            set: { newUnit in
                selectedUnit = newUnit
                amountText = newUnit == baseUnit
                    ? food.defaultAmount.formatted(.number.precision(.fractionLength(0)))
                    : "1"
            }
        )
    }

    /// Nährwerte der gewählten Menge, damit man vor dem Buchen sieht, was gebucht wird.
    private var preview: (calories: Double, protein: Double, carbs: Double, fat: Double)? {
        guard let amount, amount > 0 else { return nil }
        let factor: Double
        if let option = unitOptions.first(where: { $0.id == selectedUnit }) {
            factor = amount * option.baseAmount / 100
        } else {
            factor = food.baseAmount(for: amount, unit: selectedUnit) / 100
        }
        return (food.caloriesPer100 * factor, food.proteinPer100 * factor,
                food.carbohydratesPer100 * factor, food.fatPer100 * factor)
    }

    private var unitOptions: [NutritionUnitOption] {
        var options = [NutritionUnitOption(
            id: baseUnit,
            title: displayUnitTitle(for: baseUnit),
            symbol: displayUnitSymbol(for: baseUnit),
            baseAmount: 1
        )]

        if let pieceWeight, pieceWeight > 0, baseUnit != "portion" {
            options.append(NutritionUnitOption(
                id: "piece",
                title: "Stück",
                symbol: "Stück",
                baseAmount: pieceWeight
            ))
        }

        return options
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: VitaSpacing.medium) {
                        VitaIconTile(systemImage: "star.fill", color: VitaPalette.favorite, size: 36)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(food.name)
                                .font(.headline)
                            if let detail = NutritionFoodRow.detail(for: food) {
                                Text(detail)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }

                Section("Menge") {
                    HStack {
                        TextField("Menge", text: $amountText)
                            .keyboardType(.decimalPad)

                        if unitOptions.count > 1 {
                            Picker("Einheit", selection: unitSelection) {
                                ForEach(unitOptions) { option in
                                    Text(option.symbol).tag(option.id)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                        }
                    }

                    if selectedUnit == "piece" {
                        HStack {
                            Text("Gramm pro Stück")
                            Spacer()
                            TextField("z. B. 50", text: $pieceWeightText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 90)
                            Text("g")
                                .foregroundStyle(.secondary)
                        }
                        Text("1 Stück entspricht dieser Grammzahl.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    VitaFlowLayout {
                        ForEach(food.quickAmounts, id: \.self) { value in
                            quickAmountButton(value, unit: baseUnit)
                        }

                        if pieceWeight != nil, baseUnit != "portion" {
                            quickAmountButton(1, unit: "piece", title: "1 Stück")
                        }

                        Button {
                            selectedUnit = baseUnit
                            amountText = ""
                        } label: {
                            VitaChip(title: "Eigene Menge", systemImage: "pencil", isSelected: amountText.isEmpty, tint: accentColor)
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.vertical, VitaSpacing.xxSmall)
                }

                if let preview {
                    Section("Diese Menge") {
                        HStack(alignment: .firstTextBaseline, spacing: VitaSpacing.xxSmall) {
                            Text(VitaFormat.number(preview.calories))
                                .font(.vitaStat)
                            Text("kcal")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Text("E \(VitaFormat.decimal(preview.protein, upTo: 1)) g · K \(VitaFormat.decimal(preview.carbs, upTo: 1)) g · F \(VitaFormat.decimal(preview.fat, upTo: 1)) g")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Eiweiß \(VitaFormat.decimal(preview.protein, upTo: 1)) Gramm, Kohlenhydrate \(VitaFormat.decimal(preview.carbs, upTo: 1)) Gramm, Fett \(VitaFormat.decimal(preview.fat, upTo: 1)) Gramm")
                    }
                }

                Section {
                    Picker("Mahlzeit", selection: $selectedMealType) {
                        ForEach(NutritionMealType.allCases) { mealType in
                            Label(mealType.title, systemImage: mealType.icon)
                                .tag(mealType)
                        }
                    }
                }
            }
            .tint(accentColor.vitaReadable)
            .navigationTitle(food.name)
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: pieceWeightText) { _, _ in
                if !unitOptions.contains(where: { $0.id == selectedUnit }) {
                    selectedUnit = baseUnit
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Hinzufügen") { save() }
                        .disabled((amount ?? 0) <= 0 || (selectedUnit == "piece" && pieceWeight == nil))
                }
            }
            .alert("Lebensmittel konnte nicht gespeichert werden", isPresented: Binding(
                get: { errorMessage != nil },
                set: {
                    if !$0 {
                        errorMessage = nil
                    }
                }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "Unbekannter Speicherfehler.")
            }
        }
    }

    private func quickAmountButton(
        _ value: Double,
        unit: String,
        title: String? = nil
    ) -> some View {
        let amount = value.formatted(.number.precision(.fractionLength(0)))
        return Button {
            amountText = amount
            selectedUnit = unit
        } label: {
            VitaChip(
                title: title ?? quickAmountTitle(value, unit: unit),
                isSelected: amountText == amount && selectedUnit == unit,
                tint: accentColor
            )
        }
        .buttonStyle(.borderless)
    }

    private func quickAmountTitle(_ value: Double, unit: String) -> String {
        let number = value.formatted(.number.precision(.fractionLength(0)))
        if unit == "portion" {
            return "\(number) \(value == 1 ? "Portion" : "Portionen")"
        }
        return "\(number) \(displayUnit(for: unit))"
    }

    private func displayUnit(for unit: String) -> String {
        unitOptions.first(where: { $0.id == unit })?.symbol ?? displayUnitSymbol(for: unit)
    }

    private func displayUnitTitle(for unit: String) -> String {
        switch unit {
        case "piece": return "Stück"
        case "portion": return "Portion"
        case "ml": return "Milliliter"
        default: return "Gramm"
        }
    }

    private func displayUnitSymbol(for unit: String) -> String {
        switch unit {
        case "piece": return "Stück"
        case "portion": return "Portion"
        case "ml": return "ml"
        default: return "g"
        }
    }

    private func save() {
        guard let amount, amount > 0 else { return }

        let factor: Double
        if let unitOption = unitOptions.first(where: { $0.id == selectedUnit }) {
            factor = amount * unitOption.baseAmount / 100
        } else {
            factor = food.baseAmount(for: amount, unit: selectedUnit) / 100
        }

        if let pieceWeight,
           let favorite = favoriteFoods.first(where: { $0.id == food.id })
        {
            favorite.pieceWeight = pieceWeight
            favorite.updatedAt = .now
        }
        modelContext.insert(NutritionEntry(
            foodName: food.name,
            brand: food.brand,
            mealType: selectedMealType,
            amount: amount,
            unit: selectedUnit,
            pieceWeight: pieceWeight ?? 0,
            calories: food.caloriesPer100 * factor,
            proteinGrams: food.proteinPer100 * factor,
            carbohydratesGrams: food.carbohydratesPer100 * factor,
            fatGrams: food.fatPer100 * factor,
            sugarGrams: food.sugarPer100 * factor,
            fiberGrams: food.fiberPer100 * factor,
            saturatedFatGrams: food.saturatedFatPer100 * factor,
            saltGrams: food.saltPer100 * factor,
            date: selectedDate,
            source: food.source,
            externalFoodID: food.id
        ))

        do {
            try modelContext.save()
            dismiss()
        } catch {
            modelContext.rollback()
            errorMessage = error.localizedDescription
        }
    }
}

#Preview {
    FavoriteQuickAddView(
        selectedDate: .now,
        accentColor: .orange,
        food: NutritionFood.localCatalog[0]
    )
    .modelContainer(for: [NutritionEntry.self, FavoriteFood.self, CustomFood.self], inMemory: true)
}
