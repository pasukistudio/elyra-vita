import SwiftData
import SwiftUI

struct RecipeEditorView: View {
    @Environment(\.dismiss) var dismiss
    @Environment(\.modelContext) var modelContext
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Query(sort: \RecipeBook.createdAt) private var recipeBooks: [RecipeBook]
    @Query private var memberships: [RecipeBookMembership]
    @Query var existingRecipes: [Recipe]
    @Query(sort: \CustomFood.name) private var customFoods: [CustomFood]
    @Query(sort: \FavoriteFood.updatedAt, order: .reverse) private var favoriteFoods: [FavoriteFood]

    let recipe: Recipe?
    /// Buch, in das ein neues Rezept gleich kommt.
    private let defaultBookID: UUID?
    @State var title: String
    @FocusState var focusedField: EditorField?

    enum EditorField: Hashable {
        case importURL, title, category, note, imageURL, sourceURL
        case ingredientAmount(UUID), ingredientUnit(UUID), ingredientName(UUID)
    }
    @State var note: String
    @State var servings: Int
    @State var prepMinutes: Int
    @State var category: String
    @State var imageURL: String
    @State var sourceURL: String
    @State var ingredients: [IngredientDraft]
    @State var steps: [StepDraft]
    @State var errorMessage: String?
    @State private var importURL = ""
    @State private var confirmsImport = false
    @State private var isImporting = false
    @State var selectedBookIDs = Set<UUID>()
    /// „Neues Rezeptbuch“ direkt im Editor; das neue Buch ist gleich gewählt.
    @State private var showingNewBook = false
    @State var caloriesPerServingText = ""
    @State var proteinPerServingText = ""
    @State var carbohydratesPerServingText = ""
    @State var fatPerServingText = ""
    @State var nutritionMessage: String?
    /// Stand beim Öffnen, damit Abbrechen nur bei echten Änderungen nachfragt.
    @State private var initialSignature: String?

    @MainActor init(
        recipe: Recipe? = nil,
        ingredients: [RecipeIngredient] = [],
        steps: [RecipeStep] = [],
        defaultTitle: String = "",
        defaultServings: Int = 2,
        prefilledNutrition: RecipeNutritionTotals? = nil,
        defaultBookID: UUID? = nil
    ) {
        self.recipe = recipe
        self.defaultBookID = defaultBookID
        _title = State(initialValue: recipe?.title ?? defaultTitle)
        _note = State(initialValue: recipe?.note ?? "")
        _servings = State(initialValue: recipe?.servings ?? defaultServings)
        _prepMinutes = State(initialValue: recipe?.prepMinutes ?? 0)
        _category = State(initialValue: recipe?.category ?? "")
        _imageURL = State(initialValue: recipe?.imageURL ?? "")
        _sourceURL = State(initialValue: recipe?.sourceURL ?? "")
        _caloriesPerServingText = State(
            initialValue: recipe.map { Self.number($0.caloriesPerServing) }
                ?? prefilledNutrition.map { Self.number($0.calories) }
                ?? ""
        )
        _proteinPerServingText = State(
            initialValue: recipe.map { Self.number($0.proteinPerServing) }
                ?? prefilledNutrition.map { Self.number($0.protein) }
                ?? ""
        )
        _carbohydratesPerServingText = State(
            initialValue: recipe.map { Self.number($0.carbohydratesPerServing) }
                ?? prefilledNutrition.map { Self.number($0.carbohydrates) }
                ?? ""
        )
        _fatPerServingText = State(
            initialValue: recipe.map { Self.number($0.fatPerServing) }
                ?? prefilledNutrition.map { Self.number($0.fat) }
                ?? ""
        )
        _ingredients = State(initialValue: ingredients.sorted { $0.position < $1.position }.map(IngredientDraft.init))
        _steps = State(initialValue: steps.sorted { $0.position < $1.position }.map(StepDraft.init))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    RecipeImageView(imageURL: imageURL, appearance: RecipeAppearance(title: title, category: category, id: recipe?.id))
                        .frame(height: 132)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                    TextField("Name", text: $title)
                        .font(.title3.weight(.semibold))
                        .focused($focusedField, equals: .title)
                        .submitLabel(.done)
                        .frame(minHeight: 32)
                        .accessibilityIdentifier("recipeEditor.title")
                } footer: {
                    if recipe == nil {
                        Text("Der Name genügt. Alles andere kannst du später ergänzen.")
                    }
                }
                .listRowBackground(VitaPalette.card)

                if recipe == nil { importSection }

                Section {
                    Stepper(value: $servings, in: 1 ... max(50, servings)) {
                        Label(RecipeText.servings(servings), systemImage: "person.2")
                            .monospacedDigit()
                    }
                    Stepper(value: $prepMinutes, in: 0 ... max(600, prepMinutes), step: 5) {
                        Label(prepMinutes == 0 ? "Zeit offen" : "\(prepMinutes) Min.", systemImage: "clock")
                            .monospacedDigit()
                    }
                }
                .listRowBackground(VitaPalette.card)

                Section {
                    ForEach($ingredients) { $ingredient in
                        ingredientRow($ingredient)
                    }
                    .onDelete { ingredients.remove(atOffsets: $0) }

                    Button { addIngredient() } label: {
                        Label("Zutat hinzufügen", systemImage: "plus")
                    }
                    .accessibilityIdentifier("recipeEditor.addIngredient")
                } header: {
                    VitaListTitle(title: "Zutaten")
                } footer: {
                    Text("Menge, Einheit und Zutat, zum Beispiel 200 g Rote Linsen.")
                }
                .listRowBackground(VitaPalette.card)

                Section {
                    ForEach($steps) { $step in
                        stepRow(step: $step, number: (steps.firstIndex { $0.id == step.id } ?? 0) + 1)
                    }
                    .onDelete { steps.remove(atOffsets: $0) }

                    Button { steps.append(StepDraft(position: steps.count)) } label: {
                        Label("Schritt hinzufügen", systemImage: "plus")
                    }
                    .accessibilityIdentifier("recipeEditor.addStep")
                } header: {
                    VitaListTitle(title: "So geht es")
                }
                .listRowBackground(VitaPalette.card)

                recipeBookSection

                Section {
                    TextField("Kategorie", text: $category)
                        .focused($focusedField, equals: .category)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .note }
                    TextField("Notiz", text: $note, axis: .vertical)
                        .focused($focusedField, equals: .note)
                } header: {
                    VitaListTitle(title: "Kategorie und Notiz")
                }
                .listRowBackground(VitaPalette.card)

                Section {
                    nutrientTextField("Kalorien", text: $caloriesPerServingText, unit: "kcal", color: VitaPalette.calories)
                    nutrientTextField("Eiweiß", text: $proteinPerServingText, unit: "g", color: VitaPalette.protein)
                    nutrientTextField(
                        "Kohlenhydrate", text: $carbohydratesPerServingText, unit: "g", color: VitaPalette.carbohydrates
                    )
                    nutrientTextField("Fett", text: $fatPerServingText, unit: "g", color: VitaPalette.fat)
                    Button {
                        calculateNutrition()
                    } label: {
                        Label("Aus Zutaten berechnen", systemImage: "wand.and.stars")
                    }
                    if let nutritionMessage {
                        Text(nutritionMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    VitaListTitle(title: "Nährwerte pro Portion")
                }
                .listRowBackground(VitaPalette.card)

                Section {
                    TextField("Internetadresse des Fotos", text: $imageURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .imageURL)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .sourceURL }
                    TextField("Internetadresse des Rezepts", text: $sourceURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .sourceURL)
                        .submitLabel(.done)
                } header: {
                    VitaListTitle(title: "Foto und Quelle")
                }
                .listRowBackground(VitaPalette.card)

                if recipe != nil { importSection }
            }
            .vitaList()
            .navigationTitle(recipe == nil ? "Neues Rezept" : "Bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showingNewBook) {
                RecipeBookEditorView { book in
                    // Ein neues Buch ist persönlich; ein Rezept des Haushalts kommt nicht hinein.
                    if recipe.map({ SharedRecipes.household(of: $0.id) == nil }) ?? true {
                        selectedBookIDs = RecipeBookScopes.toggling(book.id, in: selectedBookIDs,
                                                                    household: SharedRecipes.household(of:))
                    }
                }
            }
            .vitaGuardsUnsavedChanges(hasUnsavedChanges, message: "Das Rezept ist noch nicht gespeichert.") {
                dismiss()
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern", action: save)
                        .disabled(!canSave)
                }
            }
            .vitaMessageAlert("Rezept konnte nicht gespeichert werden", message: $errorMessage, fallback: "Bitte versuche es erneut.")
            .overlay {
                if isImporting {
                    SwiftUI.ProgressView("Rezept wird übernommen …")
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .onAppear {
                // Erst die Rezeptbücher laden, dann den Stand merken; sonst gälte
                // ein Rezept in einem Buch sofort als geändert.
                guard initialSignature == nil else { return }
                if let recipe {
                    selectedBookIDs = Set(memberships.filter { $0.recipeID == recipe.id }.map(\.bookID))
                } else if let defaultBookID {
                    selectedBookIDs = [defaultBookID]
                }
                initialSignature = currentSignature
            }
        }
    }

    /// Alle Eingaben des Editors als ein Text, zum Vergleichen mit dem Stand beim Öffnen.
    private var currentSignature: String {
        [
            title, note, String(servings), String(prepMinutes), category, imageURL, sourceURL,
            caloriesPerServingText, proteinPerServingText, carbohydratesPerServingText, fatPerServingText,
            ingredients.map { "\($0.amount)|\($0.unit)|\($0.name)" }.joined(separator: ";"),
            steps.map { "\($0.instruction)|\($0.durationSeconds)" }.joined(separator: ";"),
            selectedBookIDs.map(\.uuidString).sorted().joined(separator: ","),
        ].joined(separator: "\u{1F}")
    }

    private var hasUnsavedChanges: Bool {
        guard let initialSignature else { return false }
        return currentSignature != initialSignature
    }

    func parsed(_ value: String) -> Double {
        NutritionNumberParser.parse(value) ?? 0
    }

    private func calculateNutrition() {
        // Aus dem großen Grundkatalog zählen nur die häufigen Lebensmittel und
        // exakt gleich geschriebene Namen, sonst wird aus „Reis“ schnell „Reismehl“.
        let catalog = BLSFoodCatalog.shared
        var foods = catalog.ingredientFoods + customFoods.map(\.nutritionFood) + favoriteFoods.map(\.nutritionFood)
        foods += ingredients.compactMap { catalog.food(named: $0.name) }
        var seenIDs = Set<String>()
        foods = foods.filter { seenIDs.insert($0.id).inserted }
        let values = ingredients.map { RecipeIngredientValue(amount: $0.amount, unit: $0.unit, name: $0.name) }
        let totals = RecipeNutritionCalculator().calculate(ingredients: values, foods: foods, servings: servings)
        guard totals.recognizedIngredients > 0 else {
            nutritionMessage = "Keine Zutat konnte automatisch zugeordnet werden."
            return
        }
        caloriesPerServingText = Self.number(totals.calories)
        proteinPerServingText = Self.number(totals.protein)
        carbohydratesPerServingText = Self.number(totals.carbohydrates)
        fatPerServingText = Self.number(totals.fat)
        nutritionMessage = totals.unrecognizedIngredients == 0
            ? "Alle Zutaten wurden berücksichtigt."
            : "\(totals.unrecognizedIngredients) Zutat(en) konnten nicht zugeordnet werden und müssen geprüft werden."
    }

    private static func number(_ value: Double) -> String {
        value == 0 ? "" : VitaFormat.amount(value)
    }

    /// Der Import ersetzt Name, Zutaten und Schritte: bei vorhandenen Eingaben vorher nachfragen.
    private func requestImport() {
        if hasRecipeInput { confirmsImport = true } else { importRecipe() }
    }

    private func importRecipe() {
        isImporting = true
        Task {
            do {
                let imported = try await RecipeImportService().importRecipe(from: importURL)
                await MainActor.run {
                    title = imported.title
                    note = imported.note
                    category = imported.category
                    imageURL = imported.imageURL
                    sourceURL = importURL.trimmingCharacters(in: .whitespacesAndNewlines)
                    servings = imported.servings
                    prepMinutes = imported.prepMinutes
                    ingredients = imported.ingredients.map {
                        IngredientDraft(amount: $0.amount, unit: $0.unit, name: $0.name)
                    }
                    steps = imported.steps.enumerated().map { StepDraft(instruction: $1, position: $0) }
                    isImporting = false
                }
            } catch {
                await MainActor.run {
                    isImporting = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}

private extension RecipeEditorView {
    var importSection: some View {
        Section {
            HStack(spacing: VitaSpacing.small) {
                Image(systemName: "link")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Internetadresse einfügen", text: $importURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: .importURL)
                    .submitLabel(.go)
                    .onSubmit { if canImport { requestImport() } }
                    .accessibilityIdentifier("recipeEditor.importURL")
            }
            Button {
                requestImport()
            } label: {
                Label("Rezept übernehmen", systemImage: "square.and.arrow.down")
                    .foregroundStyle(canImport ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            }
            .disabled(!canImport)
            .confirmationDialog("Rezept übernehmen?", isPresented: $confirmsImport, titleVisibility: .visible) {
                Button("Übernehmen und ersetzen", role: .destructive) { importRecipe() }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Name, Zutaten und Schritte werden durch das Rezept aus dem Internet ersetzt.")
            }
        } header: {
            VitaListTitle(title: "Aus dem Internet")
        } footer: {
            Text("Füllt Name, Zutaten und Schritte aus. Du kannst vor dem Speichern alles ändern.")
        }
        .listRowBackground(VitaPalette.card)
    }

    var canImport: Bool {
        !importURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isImporting
    }

    /// Bücher, die zum Rezept passen (siehe `RecipeBookScopes`).
    private var selectableBooks: [RecipeBook] {
        RecipeBookScopes.selectable(recipeBooks, recipe: recipe?.id, household: SharedRecipes.household(of:))
    }

    var recipeBookSection: some View {
        Section {
            if !selectableBooks.isEmpty {
                ForEach(selectableBooks) { book in
                    Button {
                        selectedBookIDs = RecipeBookScopes.toggling(book.id, in: selectedBookIDs,
                                                                    household: SharedRecipes.household(of:))
                    } label: {
                        HStack {
                            Label(book.name, systemImage: "book.closed")
                            SharedRecipeBookBadge(bookID: book.id)
                            Spacer()
                            VitaCheckmark(isOn: selectedBookIDs.contains(book.id), feedback: false)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selectedBookIDs.contains(book.id) ? .isSelected : [])
                }
            }
            Button { showingNewBook = true } label: {
                Label("Neues Rezeptbuch", systemImage: "plus")
            }
            .accessibilityIdentifier("recipeEditor.newBook")
        } header: {
            VitaListTitle(title: "Rezeptbücher")
        } footer: {
            if recipeBooks.contains(where: { SharedRecipes.isShared($0.id) }) {
                Text(recipeBookFooter)
            }
        }
        .listRowBackground(VitaPalette.card)
    }

    private var recipeBookFooter: String {
        if let recipe, SharedRecipes.isShared(recipe.id) {
            return "Das Rezept gehört deinem Haushalt und liegt nur in Büchern des Haushalts."
        }
        if recipe != nil {
            return "Um ein Rezept mit dem Haushalt zu teilen, öffne sein Buch und teile es im Menü oben rechts."
        }
        return "In einem geteilten Buch gehört das Rezept dem ganzen Haushalt. Es liegt entweder in deinen "
            + "Büchern oder in denen des Haushalts."
    }
}

struct StepDraft: Identifiable {
    let id = UUID()
    var instruction = ""
    var durationSeconds = 0
    var position = 0

    init(instruction: String = "", durationSeconds: Int = 0, position: Int = 0) {
        self.instruction = instruction
        self.durationSeconds = max(0, durationSeconds)
        self.position = position
    }

    init(_ step: RecipeStep) {
        instruction = step.instruction
        durationSeconds = step.durationSeconds
        position = step.position
    }
}

struct IngredientDraft: Identifiable {
    let id = UUID()
    var amount = ""
    var unit = ""
    var name = ""

    init(amount: String = "", unit: String = "", name: String = "") {
        self.amount = amount
        self.unit = unit
        self.name = name
    }

    init(_ ingredient: RecipeIngredient) {
        amount = ingredient.amount
        unit = ingredient.unit
        name = ingredient.name
    }
}
