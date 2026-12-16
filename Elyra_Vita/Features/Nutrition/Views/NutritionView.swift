import SwiftData
import SwiftUI

// MARK: - NutritionView

/// Tagesansicht des Ernährungstagebuchs.
struct NutritionView: View {
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.elyraAccentColor) var accentColor
    // MARK: - Abhängigkeiten

    @Environment(\.modelContext) private var modelContext

    /// Nur die Einträge des gewählten Tages; die Abfrage entsteht im `init`.
    @Query private var entries: [NutritionEntry]

    @Query(sort: \CustomFood.name)
    private var customFoods: [CustomFood]

    @Query(sort: \FavoriteFood.updatedAt, order: .reverse)
    private var favoriteFoods: [FavoriteFood]

    // MARK: - Eingaben

    let selectedDate: Date
    let calorieGoal: Int
    var onAddEntry: (NutritionMealType, Bool) -> Void = { _, _ in }
    /// Suchfeld angetippt: „Mahlzeit“ öffnet mit dem Cursor in der Suche.
    var onSearch: () -> Void = {}

    // MARK: - Zustand

    @State var editingEntry: NutritionEntry?
    @State var deletingEntry: NutritionEntry?
    @State private var favoriteErrorMessage: String?
    @State var isSelectingEntries = false
    @State var selectedEntryIDs = Set<ObjectIdentifier>()
    @State private var showingRecipeEditor = false
    @State var showingNutrientDetails = false
    @State private var library: FoodLibrary?

    /// Eigene Sammlungen, die aus dem Tagebuch erreichbar sind.
    enum FoodLibrary: Hashable {
        case favorites
        case customFoods
    }

    var diaryDay: NutritionDiaryDay {
        NutritionDiaryDay(entries: entries, day: selectedDate)
    }

    private var dayEntries: [NutritionEntry] {
        diaryDay.entries
    }

    init(
        selectedDate: Date = .now,
        calorieGoal: Int = 1800,
        onAddEntry: @escaping (NutritionMealType, Bool) -> Void = { _, _ in },
        onSearch: @escaping () -> Void = {}
    ) {
        self.selectedDate = selectedDate
        let start = Calendar.current.startOfDay(for: selectedDate)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? selectedDate
        _entries = Query(
            filter: #Predicate<NutritionEntry> { $0.date >= start && $0.date < end },
            sort: \.date,
            order: .reverse
        )
        self.calorieGoal = calorieGoal
        self.onAddEntry = onAddEntry
        self.onSearch = onSearch
    }

    // MARK: - Ansicht

    var body: some View {
        let day = diaryDay
        List {
            VitaRootHeaderSection()

            Section {
                calorieSummary(day)
            }

            // Mehrere Knöpfe in einer Zeile brauchen `.borderless`, sonst löst
            // die ganze Zeile den ersten Knopf aus.
            // Ein Einstieg: Suchen öffnet die Lebensmittelsuche, der Knopf daneben
            // den Scanner. Favoriten und eigene Lebensmittel stehen darunter.
            Section {
                VStack(alignment: .leading, spacing: VitaSpacing.medium) {
                    searchRow
                    libraryRow
                }
                .padding(.vertical, VitaSpacing.xxSmall)
            }

            ForEach(NutritionDiaryDay.meals) { meal in
                let mealEntries = day.entries(for: meal)
                Section {
                    if mealEntries.isEmpty {
                        Text("Noch nichts eingetragen")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 16))
                            // Ohne Fläche: eine leere Zeile darf nicht wie ein Feld oder Knopf aussehen.
                            .listRowBackground(Color.clear)
                            .accessibilityLabel("\(meal.title): noch nichts eingetragen")
                    } else {
                        ForEach(mealEntries) { entry in
                            entryRow(entry)
                        }
                    }
                } header: {
                    mealHeader(meal, calories: mealEntries.isEmpty ? nil : day.calories(for: meal))
                }
            }

            if !dayEntries.isEmpty {
                Section {
                    Button {
                        isSelectingEntries.toggle()
                        if !isSelectingEntries {
                            selectedEntryIDs.removeAll()
                        }
                    } label: {
                        Label(
                            isSelectingEntries ? "Auswahl abbrechen" : "Einträge auswählen",
                            systemImage: isSelectingEntries ? "xmark.circle" : "checklist"
                        )
                    }
                    if isSelectingEntries {
                        Button {
                            showingRecipeEditor = true
                        } label: {
                            Label("Als Rezept speichern", systemImage: "book.badge.plus")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .disabled(selectedEntryIDs.isEmpty)
                    }
                } footer: {
                    if isSelectingEntries {
                        Text("Die ausgewählten Lebensmittel und Mengen werden in den Rezepteditor übernommen.")
                    }
                }
            }
        }
        .vitaList()
        .navigationDestination(item: $library) { library in
            switch library {
            case .favorites:
                FavoritesView(selectedDate: selectedDate)
            case .customFoods:
                CustomFoodsView()
            }
        }
        .vitaMessageAlert("Favorit konnte nicht gespeichert werden", message: $favoriteErrorMessage, fallback: "Unbekannter Fehler")
        .sheet(item: $editingEntry) { entry in
            AddNutritionEntryView(
                selectedDate: selectedDate,
                entryToEdit: entry
            )
            .presentationDetents([.medium, .large])
            .vitaSheetBackground()
            .presentationDragIndicator(.visible)
        }
        .sheet(
            isPresented: $showingRecipeEditor,
            onDismiss: {
                isSelectingEntries = false
                selectedEntryIDs.removeAll()
            },
            content: {
                RecipeEditorView(
                    ingredients: recipeIngredients,
                    defaultTitle: "Meine Mahlzeit",
                    defaultServings: 1,
                    prefilledNutrition: recipeNutrition
                )
            }
        )
    }

    // MARK: - Such-Einstieg

    private var searchRow: some View {
        HStack(spacing: VitaSpacing.medium) {
            Button(action: onSearch) {
                HStack(spacing: VitaSpacing.small) {
                    Image(systemName: "magnifyingglass")
                        .accessibilityHidden(true)
                    // Bei sehr großer Schrift kurz, damit nichts getrennt wird.
                    Text(dynamicTypeSize.isAccessibilitySize ? "Suchen" : "Lebensmittel suchen")
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
                // Feste Farbe statt `.secondary`: randlose Knöpfe würden sonst die Akzentfarbe nehmen.
                .foregroundStyle(Color.secondary)
                .padding(.horizontal, VitaSpacing.medium)
                .padding(.vertical, VitaSpacing.xSmall)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Lebensmittel suchen")
            .accessibilityIdentifier("nutrition.search")

            Button { onAddEntry(.suggested(), true) } label: {
                Image(systemName: "barcode.viewfinder")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(accentColor.vitaReadable)
                    .frame(width: 44, height: 44)
                    .background(accentColor.opacity(0.14), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Barcode scannen")
            .accessibilityIdentifier("nutrition.scan")
        }
    }

    private var libraryRow: some View {
        let chips = Group {
            Button { library = .favorites } label: {
                VitaChip(
                    title: "Favoriten",
                    systemImage: "star.fill",
                    isSelected: false
                )
            }
            .accessibilityLabel("Meine Favoriten, \(favoriteFoods.count)")
            .accessibilityIdentifier("nutrition.favorites")

            Button { library = .customFoods } label: {
                VitaChip(
                    // Bei großer Schrift kurz, damit der Chip nicht umbricht.
                    title: dynamicTypeSize.isAccessibilitySize ? "Eigene" : "Meine Lebensmittel",
                    systemImage: "tray.full.fill",
                    isSelected: false
                )
            }
            .accessibilityLabel("Meine Lebensmittel, \(customFoods.count)")
            .accessibilityIdentifier("nutrition.customFoods")
        }
        .buttonStyle(.borderless)
        return VitaFlowLayout { chips }
    }

    // MARK: - Logbuch

    private var selectedEntries: [NutritionEntry] {
        dayEntries.filter { selectedEntryIDs.contains(ObjectIdentifier($0)) }
    }

    private var recipeIngredients: [RecipeIngredient] {
        selectedEntries.enumerated().map { index, entry in
            RecipeIngredient(
                recipeID: UUID(),
                name: entry.foodName,
                amount: VitaFormat.amount(entry.amount),
                unit: displayUnit(for: entry.unit),
                position: index
            )
        }
    }

    private var recipeNutrition: RecipeNutritionTotals {
        RecipeNutritionTotals(
            calories: selectedEntries.reduce(0) { $0 + $1.calories },
            protein: selectedEntries.reduce(0) { $0 + $1.proteinGrams },
            carbohydrates: selectedEntries.reduce(0) { $0 + $1.carbohydratesGrams },
            fat: selectedEntries.reduce(0) { $0 + $1.fatGrams },
            recognizedIngredients: selectedEntries.count
        )
    }

    // MARK: - Änderungen

    /// Prüft nur die ID: Jeder Weg in `nutritionFood(for:)` liefert ein
    /// Lebensmittel mit `NutritionFood.id(for:)`, der Grundkatalog muss
    /// dafür nicht geladen werden.
    func isFavorite(_ entry: NutritionEntry) -> Bool {
        let id = NutritionFood.id(for: entry)
        return favoriteFoods.contains { $0.id == id }
    }

    func toggleFavorite(_ entry: NutritionEntry) {
        Task {
            // Den Grundkatalog im Hintergrund lesen, bevor das Lebensmittel
            // aufgelöst wird, sonst wartet die Oberfläche auf die Datei.
            await BLSFoodCatalog.shared.prepare()
            applyFavoriteToggle(entry)
        }
    }

    private func applyFavoriteToggle(_ entry: NutritionEntry) {
        guard entry.modelContext != nil else { return }
        let food = nutritionFood(for: entry)

        if let favorite = favoriteFoods.first(where: { $0.id == food.id }) {
            modelContext.delete(favorite)
        } else {
            modelContext.insert(FavoriteFood(food: food))
        }

        PersistenceErrorReporter.save(modelContext, operation: "Favorit ändern") { favoriteErrorMessage = $0 }
    }

    /// Rekonstruiert die gemeinsame Lebensmittel-Darstellung aus dem Eintrag.
    /// Für bekannte Lebensmittel bleiben vollständige Nährwerte und
    /// Stückangaben erhalten; der Fallback deckt ältere Einträge ab.
    private func nutritionFood(for entry: NutritionEntry) -> NutritionFood {
        if let favorite = favoriteFoods.first(where: { $0.id == entry.externalFoodID }) {
            return favorite.nutritionFood
        }

        if let customFood = customFoods.first(where: { $0.nutritionFood.id == entry.externalFoodID }) {
            return customFood.nutritionFood
        }

        if let catalogFood = BLSFoodCatalog.shared.food(withID: entry.externalFoodID) {
            return catalogFood
        }

        return NutritionFood.from(entry: entry)
    }

    func displayUnit(for unit: String) -> String {
        unit == "piece" ? "Stück" : unit
    }

    func deleteEntry() {
        guard let deletingEntry else { return }
        modelContext.delete(deletingEntry)
        if PersistenceErrorReporter.save(modelContext, operation: "Ernährungseintrag löschen") {
            self.deletingEntry = nil
        }
    }
}
