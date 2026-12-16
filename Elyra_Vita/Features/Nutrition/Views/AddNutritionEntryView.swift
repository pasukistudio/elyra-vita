import Foundation
import PasukiUI
import SwiftData
import SwiftUI

// MARK: - AddNutritionEntryView

/// Erfasst ein lokales Lebensmittel mit frei anpassbarer Menge.
struct AddNutritionEntryView: View {
    // MARK: - Abhängigkeiten

    @Environment(\.dismiss) var dismiss
    @Environment(\.modelContext) var modelContext

    @Query(sort: \CustomFood.name)
    var customFoods: [CustomFood]

    @Query(sort: \NutritionEntry.updatedAt, order: .reverse)
    var nutritionEntries: [NutritionEntry]

    @Query(sort: \FavoriteFood.updatedAt, order: .reverse)
    var favoriteFoods: [FavoriteFood]

    // MARK: - Eingaben

    let selectedDate: Date
    @Environment(\.elyraAccentColor) var accentColor
    let entryToEdit: NutritionEntry?
    let initialFood: NutritionFood?
    let initialMealType: NutritionMealType
    let startWithScanner: Bool
    /// Über das Suchfeld im Tagebuch geöffnet: Cursor gleich in die Suche.
    let startWithSearch: Bool
    @FocusState var searchFocused: Bool

    // MARK: - Zustand

    @State var searchText = ""
    @State var selectedFood: NutritionFood?
    @State var remoteFoods: [NutritionFood] = []
    /// Früher geladene Produkte aus dem lokalen Cache; nur für die Suche.
    @State var cachedFoods: [NutritionFood] = []
    let catalog: any FoodCatalog = BLSFoodCatalog.shared
    /// Häufige Grundlebensmittel für die Liste ohne Suchbegriff.
    @State var browseFoods: [NutritionFood] = []
    /// Treffer des Grundkatalogs zum Suchbegriff; werden im Hintergrund gesucht.
    @State var catalogFoods: [NutritionFood] = []
    @State var isLoadingRemoteFoods = false
    @State var scannerPresented = false
    @State var customFoodSheetPresented = false
    @State var customFoodBarcode: String?
    /// Produkt, das Open Food Facts ohne Nährwerte kennt; bietet das vorbefüllte Anlegen an.
    @State var incompleteProduct: IncompleteProduct?
    @State var customFoodPrefill: IncompleteProduct?
    @State var errorMessage: String?
    @State var amountText = "100"
    @State var pieceWeightText = ""
    @State var selectedUnit = "g"
    /// Die Einheit wurde beim Wählen eines Lebensmittels gesetzt: die gemerkte Menge
    /// bleibt dann stehen, statt auf 100 oder 1 zurückgesetzt zu werden.
    @State var keepsAmountOnUnitChange = false
    @State var selectedMealType: NutritionMealType = .suggested()
    @State var caloriesText = ""
    @State var proteinText = ""
    @State var carbohydratesText = ""
    @State var fatText = ""
    @State var sugarText = ""
    @State var fiberText = ""
    @State var saturatedFatText = ""
    @State var saltText = ""
    @State var foodFilter: FoodFilter = .all
    @State var savedFoodCount = 0
    /// `onAppear` kommt nach dem Scanner erneut; dann bleibt die Wahl des Nutzers stehen.
    @State private var didPrepare = false
    /// Stand beim Öffnen eines Eintrags. Solange er gleich bleibt, behalten die
    /// gespeicherten Nährwerte ihren Wert, statt neu berechnet zu werden.
    @State var editBaseline: EditBaseline?
    /// Alle Eingaben beim Öffnen eines Eintrags, um Änderungen zu erkennen.
    @State var editSnapshot: [AnyHashable]?

    init(
        selectedDate: Date,
        entryToEdit: NutritionEntry? = nil,
        initialFood: NutritionFood? = nil,
        initialMealType: NutritionMealType = .suggested(),
        startWithScanner: Bool = false,
        startWithSearch: Bool = false
    ) {
        self.selectedDate = selectedDate
        self.entryToEdit = entryToEdit
        self.initialFood = initialFood
        self.initialMealType = initialMealType
        self.startWithScanner = startWithScanner
        self.startWithSearch = startWithSearch
        _selectedFood = State(initialValue: initialFood)
    }

    // MARK: - Ansicht

    var body: some View {
        NavigationStack {
            formContent
                .navigationTitle(BookingDayTitle.title("Mahlzeit", for: selectedDate))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Fertig") {
                            UIApplication.shared.sendAction(
                                #selector(UIResponder.resignFirstResponder),
                                to: nil, from: nil, for: nil
                            )
                        }
                    }

                    ToolbarItem(placement: .confirmationAction) {
                        Button(entryToEdit == nil && savedFoodCount > 0 ? "Fertig" : "Speichern") {
                            if selectedFood == nil && entryToEdit == nil {
                                dismiss()
                            } else {
                                save(finishBatch: true)
                            }
                        }
                        .disabled(!canFinish)
                    }
                }
                .vitaGuardsUnsavedChanges(
                    hasUnsavedInput,
                    message: entryToEdit == nil
                        ? "Das gewählte Lebensmittel ist noch nicht eingetragen."
                        : "Deine Änderungen am Eintrag sind noch nicht gespeichert."
                ) { dismiss() }
                .onAppear(perform: prepareForEditing)
                // Nach einer Auswahl kann ein neu geladenes Produkt dazugekommen sein.
                .task(id: selectedFood?.id) {
                    cachedFoods = await FoodProductCache.shared.allFoods()
                }
                .task {
                    await catalog.prepare()
                    browseFoods = catalog.browseFoods
                }
                .task(id: searchText) {
                    let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                    let matches = query.isEmpty
                        ? []
                        : await catalog.search(query, limit: FoodSearchResults.catalogLimit)
                    // Eine neuere Eingabe hat diese Suche überholt.
                    if !Task.isCancelled {
                        catalogFoods = matches
                    }
                }
                .task(id: "\(searchText)|\(foodFilter.rawValue)") {
                    await searchRemoteFoods()
                }
                .onChange(of: searchText) { _, newValue in
                    if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        foodFilter = .all
                    }
                }
                .onChange(of: scannerPresented) { _, isPresented in
                    if isPresented {
                        // Der Scanner ist ein eigener Flow. Ein eventuell noch
                        // vorhandener Custom-Food-Zustand darf ihn niemals
                        // überlagern.
                        customFoodSheetPresented = false
                    }
                }
                .onChange(of: amountText) { _, newValue in
                    guard hasChangedSinceOpening, let selectedFood,
                          let amount = NutritionNumberParser.parse(newValue),
                          amount > 0 else { return }
                    setNutritionFields(for: selectedFood, amount: amount, unit: selectedUnit)
                }
                .onChange(of: selectedUnit) { _, newUnit in
                    let keepsAmount = keepsAmountOnUnitChange
                    keepsAmountOnUnitChange = false
                    guard hasChangedSinceOpening, let selectedFood else { return }
                    if entryToEdit == nil, !keepsAmount {
                        amountText = newUnit == NutritionUnitFormatter.baseUnit(for: selectedFood.unit) ? "100" : "1"
                    }
                    guard let amount = NutritionNumberParser.parse(amountText) else { return }
                    setNutritionFields(for: selectedFood, amount: amount, unit: newUnit)
                }
                .onChange(of: pieceWeightText) { _, _ in
                    guard hasChangedSinceOpening else { return }
                    if !selectedUnitOptions.contains(where: { $0.id == selectedUnit }) {
                        selectedUnit = selectedFood?.unit ?? "g"
                    }
                    guard let selectedFood,
                          let amount = parsedAmount,
                          amount > 0 else { return }
                    setNutritionFields(for: selectedFood, amount: amount, unit: selectedUnit)
                }
                .fullScreenCover(isPresented: $scannerPresented) {
                    BarcodeScannerScreen { outcome in
                        scannerPresented = false
                        Task { @MainActor in
                            // Erst den Scanner vollständig schließen, danach
                            // Produkt übernehmen oder das Anlegen öffnen.
                            try? await Task.sleep(for: .milliseconds(350))
                            handleScan(outcome)
                        }
                    }
                }
                .sheet(isPresented: $customFoodSheetPresented, onDismiss: {
                    customFoodBarcode = nil
                    customFoodPrefill = nil
                }) {
                    AddCustomFoodView(initialBarcode: customFoodBarcode, prefill: customFoodPrefill) { food in
                        selectFood(food)
                        customFoodSheetPresented = false
                    }
                    .presentationDetents([.large])
                    .vitaSheetBackground()
                    .presentationDragIndicator(.visible)
                }
                .alert("Keine Nährwerte hinterlegt", isPresented: $incompleteProduct.isPresent, presenting: incompleteProduct) { product in
                    Button("Selbst anlegen") {
                        customFoodBarcode = product.barcode
                        customFoodPrefill = product
                        incompleteProduct = nil
                        customFoodSheetPresented = true
                    }
                    Button("Abbrechen", role: .cancel) { incompleteProduct = nil }
                } message: { product in
                    let name = product.name.isEmpty ? "Dieses Produkt" : "„\(product.name)“"
                    Text("\(name) ist bei Open Food Facts bekannt, aber ohne Kalorien. "
                        + "Du kannst es mit den Werten von der Packung selbst anlegen. Name und Barcode sind schon eingetragen.")
                }
                .vitaMessageAlert("Hinweis", message: $errorMessage)
        }
        .tint(accentColor.vitaReadable)
    }
}

extension AddNutritionEntryView {
    var filteredFoods: [NutritionFood] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let ownFoods = customFoods.map(\.nutritionFood)

        switch foodFilter {
        case .all:
            guard !query.isEmpty else { return ownFoods + browseFoods }
            return FoodSearchResults.merge(
                query: query,
                own: ownFoods,
                cached: cachedFoods,
                catalog: catalogFoods,
                remote: remoteFoods
            )
        case .favorites:
            return FoodSearch.ranked(favoriteFoodsForDisplay, query: query)
        case .recent:
            return FoodSearch.ranked(recentlyUsedFoods, query: query)
        }
    }

    private var favoriteFoodsForDisplay: [NutritionFood] {
        favoriteFoods.map(\.nutritionFood)
    }

    /// Liefert die zuletzt geloggten Lebensmittel aus allen Quellen.
    /// Dazu gehören auch gescannte Open-Food-Facts-Produkte.
    private var recentlyUsedFoods: [NutritionFood] {
        var seenIDs = Set<String>()
        let foods: [NutritionFood] = nutritionEntries.compactMap { entry in
            let key = entry.externalFoodID.isEmpty
                ? "\(entry.source)-\(entry.foodName)"
                : entry.externalFoodID

            guard seenIDs.insert(key).inserted else { return nil }
            return nutritionFood(for: entry)
        }

        return Array(foods.prefix(12))
    }

    private func nutritionFood(for entry: NutritionEntry) -> NutritionFood {
        if let favorite = favoriteFoods.first(where: { $0.id == entry.externalFoodID }) {
            return favorite.nutritionFood
        }

        if let customFood = customFoods.first(where: { $0.nutritionFood.id == entry.externalFoodID }) {
            return customFood.nutritionFood
        }

        if let catalogFood = catalog.food(withID: entry.externalFoodID) {
            return catalogFood
        }

        return NutritionFood.from(entry: entry)
    }

    /// Wahr, sobald Menge, Einheit oder Stückgewicht anders sind als beim Öffnen.
    var hasChangedSinceOpening: Bool {
        guard let baseline = editBaseline else { return true }
        let current = EditBaseline(amount: amountText, unit: selectedUnit, pieceWeight: pieceWeightText)
        if current == baseline {
            return false
        }
        editBaseline = nil
        return true
    }

    var parsedAmount: Double? {
        NutritionNumberParser.parse(amountText)
    }

    private var canSaveCurrentFood: Bool {
        selectedFood != nil
            && (parsedAmount ?? 0) > 0
            && nutritionValues != nil
            && (selectedUnit != "piece" || pieceWeight != nil)
    }

    private var canFinish: Bool {
        if entryToEdit != nil {
            return canSaveCurrentFood
        }
        return selectedFood == nil ? savedFoodCount > 0 : canSaveCurrentFood
    }

    var pieceWeight: Double? {
        guard let value = NutritionNumberParser.parse(pieceWeightText), value > 0 else { return nil }
        return value
    }

    var selectedUnitOptions: [NutritionUnitOption] {
        guard let selectedFood else { return [] }
        let baseUnit = NutritionUnitFormatter.baseUnit(for: selectedFood.unit)
        if baseUnit == "portion" {
            return selectedFood.unitOptions
        }
        var options = [NutritionUnitOption(
            id: baseUnit,
            title: NutritionUnitFormatter.title(for: baseUnit),
            symbol: NutritionUnitFormatter.symbol(for: baseUnit),
            baseAmount: 1
        )]

        options.append(NutritionUnitOption(
            id: "piece",
            title: "Stück",
            symbol: "Stück",
            baseAmount: pieceWeight ?? 1
        ))

        if let serving = selectedFood.servingOption {
            options.append(serving)
        }

        return options
    }

    var baseAmountDescription: String? {
        guard let selectedFood,
              selectedUnit != selectedFood.unit,
              let amount = parsedAmount,
              amount > 0 else { return nil }

        let baseAmount = selectedUnitOptions
            .first(where: { $0.id == selectedUnit })
            .map { amount * $0.baseAmount }
            ?? selectedFood.baseAmount(for: amount, unit: selectedUnit)
        let formattedAmount = baseAmount.rounded() == baseAmount
            ? String(Int(baseAmount))
            : NutritionNumberParser.format(baseAmount)

        return "entspricht ca. \(formattedAmount) \(selectedFood.unit)"
    }

    var nutritionValues: [Double]? {
        let values = [caloriesText, proteinText, carbohydratesText, fatText,
                      sugarText, fiberText, saturatedFatText, saltText]
            .map(NutritionNumberParser.parse)

        guard values.allSatisfy({ $0.map { $0 >= 0 } ?? false }) else { return nil }
        return values.compactMap { $0 }
    }

    func selectFood(_ food: NutritionFood) {
        let recentEntry = recentlyUsedEntry(for: food)
        let savedPieceWeight = recentEntry.flatMap { $0.pieceWeight > 0 ? $0.pieceWeight : nil }
            ?? favoriteFoods.first(where: { $0.id == food.id })?.pieceWeight
            ?? nutritionEntries.first(where: { $0.externalFoodID == food.id && $0.pieceWeight > 0 })?.pieceWeight
        selectedFood = food
        pieceWeightText = savedPieceWeight.map(NutritionNumberParser.format)
            ?? food.pieceWeight.map(NutritionNumberParser.format)
            ?? ""
        searchText = ""
        amountText = recentEntry.map { NutritionNumberParser.format($0.amount) }
            ?? (food.servingOption != nil ? "1" : "100")
        // Ohne frühere Eingabe startet ein Produkt mit Portionsangabe bei einer Portion.
        let defaultUnit = food.servingOption != nil ? "serving" : NutritionUnitFormatter.baseUnit(for: food.unit)
        let rememberedUnit = recentEntry?.unit ?? defaultUnit
        let unit = selectedUnitOptions.contains(where: { $0.id == rememberedUnit })
            ? rememberedUnit
            : NutritionUnitFormatter.baseUnit(for: food.unit)
        if unit != selectedUnit {
            keepsAmountOnUnitChange = true
            selectedUnit = unit
        }
        let amount = parsedAmount ?? 100
        setNutritionFields(for: food, amount: amount, unit: selectedUnit)
    }

    private func setNutritionFields(for food: NutritionFood, amount: Double, unit: String) {
        let factor = selectedUnitOptions
            .first(where: { $0.id == unit })
            .map { amount * $0.baseAmount / 100 }
            ?? food.baseAmount(for: amount, unit: unit) / 100
        caloriesText = NutritionNumberParser.format((food.caloriesPer100 * factor).rounded())
        proteinText = NutritionNumberParser.format(food.proteinPer100 * factor)
        carbohydratesText = NutritionNumberParser.format(food.carbohydratesPer100 * factor)
        fatText = NutritionNumberParser.format(food.fatPer100 * factor)
        sugarText = NutritionNumberParser.format(food.sugarPer100 * factor)
        fiberText = NutritionNumberParser.format(food.fiberPer100 * factor)
        saturatedFatText = NutritionNumberParser.format(food.saturatedFatPer100 * factor)
        saltText = NutritionNumberParser.format(food.saltPer100 * factor)
    }

    private func setNutritionFields(from entry: NutritionEntry) {
        caloriesText = NutritionNumberParser.format(entry.calories.rounded())
        proteinText = NutritionNumberParser.format(entry.proteinGrams)
        carbohydratesText = NutritionNumberParser.format(entry.carbohydratesGrams)
        fatText = NutritionNumberParser.format(entry.fatGrams)
        sugarText = NutritionNumberParser.format(entry.sugarGrams)
        fiberText = NutritionNumberParser.format(entry.fiberGrams)
        saturatedFatText = NutritionNumberParser.format(entry.saturatedFatGrams)
        saltText = NutritionNumberParser.format(entry.saltGrams)
    }

    /// Eingaben, die beim Schließen verloren gingen.
    var editInputs: [AnyHashable] {
        [selectedFood?.id, selectedMealType, amountText, selectedUnit, pieceWeightText, caloriesText, proteinText,
         carbohydratesText, fatText, sugarText, fiberText, saturatedFatText, saltText]
    }

    /// Neu: ein gewähltes, noch nicht eingetragenes Lebensmittel (schon
    /// eingetragene der Sammlung sind gespeichert). Bearbeiten: jede Änderung.
    var hasUnsavedInput: Bool {
        if entryToEdit != nil { return editSnapshot.map { $0 != editInputs } ?? false }
        return selectedFood != nil
    }

    private func prepareForEditing() {
        guard !didPrepare else { return }
        didPrepare = true
        if let entryToEdit {
            selectedMealType = entryToEdit.mealType
            amountText = NutritionNumberParser.format(entryToEdit.amount)
            selectedFood = catalog.food(withID: entryToEdit.externalFoodID)
                ?? customFoods.map(\.nutritionFood).first { $0.id == entryToEdit.externalFoodID }
                ?? customFoods.map(\.nutritionFood).first { $0.name == entryToEdit.foodName }
                ?? nutritionFood(for: entryToEdit)
            selectedUnit = entryToEdit.unit
            pieceWeightText = entryToEdit.pieceWeight > 0
                ? NutritionNumberParser.format(entryToEdit.pieceWeight)
                : ""
            if let selectedFood, !selectedUnitOptions.contains(where: { $0.id == selectedUnit }) {
                selectedUnit = selectedFood.unit
            }
            setNutritionFields(from: entryToEdit)
            editBaseline = EditBaseline(amount: amountText, unit: selectedUnit, pieceWeight: pieceWeightText)
            editSnapshot = editInputs
        } else {
            selectedMealType = initialMealType
            if startWithSearch {
                // Kurz warten, bis das Blatt steht; sonst greift der Fokus nicht.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(350))
                    searchFocused = true
                }
            }
            if startWithScanner {
                // Erst wenn der Dialog fertig eingeblendet ist; direkt beim
                // Öffnen würde iOS den Scanner nicht zeigen.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(800))
                    scannerPresented = true
                }
            }
            if let initialFood {
                pieceWeightText = initialFood.pieceWeight.map(NutritionNumberParser.format) ?? ""
                selectedUnit = NutritionUnitFormatter.baseUnit(for: initialFood.unit)
                amountText = "100"
                setNutritionFields(for: initialFood, amount: 100, unit: selectedUnit)
            }
        }
    }
}

// MARK: - EditBaseline

struct EditBaseline: Equatable {
    let amount: String
    let unit: String
    let pieceWeight: String
}
