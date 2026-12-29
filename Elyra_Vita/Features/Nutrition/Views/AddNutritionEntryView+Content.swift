import SwiftUI

extension AddNutritionEntryView {
    var formContent: some View {
        Form {
            Group {
                if selectedFood == nil {
                    Section {
                        // Suchfeld und Scanner teilen sich eine Zeile; der Scanner ist
                        // ein eigener Knopf, damit beide getrennt auslösen.
                        HStack(spacing: VitaSpacing.small) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            TextField("Lebensmittel suchen", text: $searchText)
                                .focused($searchFocused)
                                .textInputAutocapitalization(.never)
                                // Markennamen und Produkte wie "Skyr" nicht umschreiben lassen.
                                .autocorrectionDisabled()
                                .submitLabel(.search)
                                .accessibilityIdentifier("addFood.search")
                            if !searchText.isEmpty {
                                Button {
                                    searchText = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.tertiary)
                                        .frame(minWidth: 32, minHeight: 44)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Suche löschen")
                            }
                            Button {
                                scannerPresented = true
                            } label: {
                                Image(systemName: "barcode.viewfinder")
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(.tint)
                                    .frame(width: 44, height: 44)
                                    .background(.tint.opacity(0.14), in: Circle())
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Barcode scannen")
                        }

                        if !isSearching { mealPicker }

                        filterChips

                        if !isSearching { customFoodButton }
                    } footer: {
                        if savedFoodCount > 0 {
                            Label("\(savedFoodCount) Lebensmittel erfasst", systemImage: "checkmark.circle.fill")
                        }
                    }
                }

                Section("Lebensmittel") {
                    if let selectedFood {
                        HStack {
                            NutritionFoodRow(
                                food: selectedFood,
                                isFavorite: isFavorite(selectedFood)
                            )
                            Button("Ändern") { self.selectedFood = nil }
                                .font(.caption.weight(.semibold))
                        }
                    } else {
                        if isLoadingRemoteFoods {
                            HStack(spacing: 8) {
                                SwiftUI.ProgressView()
                                Text("Open Food Facts wird durchsucht …")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        ForEach(filteredFoods) { food in
                            Button {
                                Task { await choose(food) }
                            } label: {
                                NutritionFoodRow(
                                    food: food,
                                    isFavorite: isFavorite(food),
                                    origin: FoodOrigin(food: food, catalog: catalog)
                                )
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button(
                                    isFavorite(food)
                                        ? "Aus Favoriten entfernen"
                                        : "Als Favorit markieren",
                                    systemImage: isFavorite(food) ? "star.slash" : "star"
                                ) {
                                    toggleFavorite(food)
                                }
                            }
                        }
                    }
                }

                // Beim Suchen stehen die Treffer oben, sonst verdeckt sie die Tastatur.
                if selectedFood == nil, isSearching {
                    Section {
                        customFoodButton
                        mealPicker
                    }
                }

                if selectedFood != nil {
                    Section("Menge") {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                TextField("Menge", text: $amountText)
                                    .keyboardType(.decimalPad)

                                Picker("Einheit", selection: $selectedUnit) {
                                    ForEach(selectedUnitOptions) { option in
                                        Text(option.symbol).tag(option.id)
                                    }
                                }
                                .pickerStyle(.menu)
                                .labelsHidden()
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

                            if let baseAmountDescription {
                                Text(baseAmountDescription)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        mealPicker
                    }

                    Section {
                        NutritionValueField(title: "Kalorien", text: $caloriesText, unit: "kcal")
                        NutritionValueField(title: "Eiweiß", text: $proteinText, unit: "g")
                        NutritionValueField(title: "Kohlenhydrate", text: $carbohydratesText, unit: "g")
                        NutritionValueField(title: "Fett", text: $fatText, unit: "g")
                        NutritionValueField(title: "Zucker", text: $sugarText, unit: "g")
                        NutritionValueField(title: "Ballaststoffe", text: $fiberText, unit: "g")
                        NutritionValueField(title: "Gesättigte Fettsäuren", text: $saturatedFatText, unit: "g")
                        NutritionValueField(title: "Salz", text: $saltText, unit: "g")
                    } header: {
                        Text("Nährwerte für diese Menge")
                    } footer: {
                        if let unknown = selectedFood?.unknownNutrients, !unknown.isEmpty, entryToEdit == nil {
                            Text("Nicht angegeben: \(unknown.joined(separator: ", ")). "
                                + "Diese Werte stehen auf 0 und gelten als unbekannt. Du kannst sie ergänzen.")
                        }
                    }

                    if entryToEdit == nil {
                        Section {
                            if savedFoodCount > 0 {
                                Text("\(savedFoodCount) Lebensmittel erfasst")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Button {
                                save(finishBatch: false)
                            } label: {
                                Text("Speichern und weiteres eintragen")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity, minHeight: 32)
                            }
                            .buttonStyle(.vitaProminent)
                            .disabled(!canSaveCurrentFood)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                        }
                    }
                }
            }
            .listRowBackground(VitaPalette.card)
        }
        .vitaForm()
    }

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Bei sehr großer Schrift steht die Auswahl unter dem Wort, sonst wird sie gekürzt.
    @ViewBuilder
    private var mealPicker: some View {
        let picker = Picker("Mahlzeit", selection: $selectedMealType) {
            ForEach(NutritionMealType.allCases) { Text($0.title).tag($0) }
        }
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 0) {
                Text("Mahlzeit").accessibilityHidden(true)
                picker.labelsHidden().padding(.leading, -VitaSpacing.medium)
            }
        } else {
            picker
        }
    }

    private var customFoodButton: some View {
        Button {
            customFoodSheetPresented = true
        } label: {
            Label("Eigenes Lebensmittel anlegen", systemImage: "plus.circle")
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Filter als Chips: Alle, Favoriten, Zuletzt.
    private var filterChips: some View {
        let chips = ForEach(FoodFilter.allCases) { filter in
            Button {
                foodFilter = filter
            } label: {
                VitaChip(title: filter.title, isSelected: foodFilter == filter)
            }
            .buttonStyle(.borderless)
            .accessibilityAddTraits(foodFilter == filter ? .isSelected : [])
        }
        return VitaFlowLayout { chips }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Lebensmittelfilter")
    }
}
