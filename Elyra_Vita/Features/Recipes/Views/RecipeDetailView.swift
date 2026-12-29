import SwiftData
import SwiftUI

// MARK: - RecipePage

/// Ein Rezept als Seite. Verschwindet es, etwa auf einem anderen Gerät
/// gelöscht, steht das da, statt dass die Seite Gelöschtes zeigt.
struct RecipePage: View {
    @Query private var recipes: [Recipe]

    init(id: UUID) {
        _recipes = Query(filter: #Predicate { $0.id == id })
    }

    var body: some View {
        if let recipe = recipes.first {
            RecipeDetailView(recipe: recipe)
        } else {
            VitaEmptyState(
                title: "Dieses Rezept gibt es nicht mehr", systemImage: "fork.knife",
                message: "Es wurde gelöscht oder nicht mehr mit dir geteilt.", tint: VitaPalette.quietText
            ) {}
                .vitaPageBackground()
        }
    }
}

// MARK: - RecipeDetailView

struct RecipeDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    /// Der auf Heute gewählte Tag; „Gegessen“ wird darauf gebucht.
    @Environment(\.bookingDay) private var bookingDay
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Query private var ingredients: [RecipeIngredient]
    @Query private var steps: [RecipeStep]
    @Query(sort: \RecipeBook.createdAt) private var books: [RecipeBook]
    @Query private var memberships: [RecipeBookMembership]
    @Query(sort: ShoppingList.pageOrder) private var shoppingLists: [ShoppingList]
    @Query private var shoppingItems: [ShoppingListItem]
    let recipe: Recipe
    @State private var showingCookingMode = false
    @State private var showingPortions = false
    @State private var showingEditor = false
    @State private var confirmsDeletion = false
    @State private var chosenServings: Int?
    /// Zutaten, die schon zu Hause sind.
    @State private var checkedIngredientIDs = Set<UUID>()
    /// Zutat und Artikel, den sie in diesem Besuch auf die Einkaufsliste gebracht hat.
    @State private var addedItems: [UUID: UUID] = [:]

    init(recipe: Recipe) {
        self.recipe = recipe
        let id = recipe.id
        _ingredients = Query(filter: #Predicate { $0.recipeID == id }, sort: \.position)
        _steps = Query(filter: #Predicate { $0.recipeID == id }, sort: \.position)
        _memberships = Query(filter: #Predicate { $0.recipeID == id })
    }

    private var baseServings: Int { max(recipe.servings, 1) }
    private var servings: Int { chosenServings ?? baseServings }
    private var hasNutrition: Bool {
        recipe.caloriesPerServing > 0 || recipe.proteinPerServing > 0
            || recipe.carbohydratesPerServing > 0 || recipe.fatPerServing > 0
    }

    var body: some View {
        List {
            head
            ingredientSection
            stepSection
            if hasNutrition { nutritionSection }
            if !recipe.note.isEmpty {
                Section {
                    Text(recipe.note)
                } header: {
                    VitaListTitle(title: "Notiz")
                }
                .listRowBackground(VitaPalette.card)
            }
            if let source = RecipeSource(recipe.sourceURL) {
                Section { sourceLink(source) }
                    .listRowBackground(VitaPalette.card)
            }
        }
        .vitaList()
        .navigationTitle(recipe.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .sheet(isPresented: $showingPortions) {
            RecipePortionsSheet(recipeTitle: recipe.title, caloriesPerServing: recipe.caloriesPerServing, day: bookingDay ?? .now) {
                RecipeStore.logEaten(recipe, portions: $0, day: bookingDay ?? .now, in: modelContext)
            }
        }
        .sheet(isPresented: $showingEditor) {
            RecipeEditorView(recipe: recipe, ingredients: ingredients, steps: steps)
        }
        .confirmationDialog("Rezept löschen?", isPresented: $confirmsDeletion, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) { delete() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("\"\(recipe.title)\" wird dauerhaft entfernt."
                + SharedRecipes.deletionNote(for: recipe.id, kind: "Das Rezept"))
        }
        .fullScreenCover(isPresented: $showingCookingMode) {
            CookingModeView(recipe: recipe, ingredients: ingredients, steps: steps, servings: servings)
        }
    }

    // MARK: - Leiste

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button { RecipeStore.toggleFavorite(recipe, in: modelContext) } label: {
                Image(systemName: recipe.isFavorite ? "star.fill" : "star")
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(recipe.isFavorite ? "Aus Favoriten entfernen" : "Zu Favoriten")
            .accessibilityIdentifier("recipeDetail.favorite")
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("Bearbeiten", systemImage: "pencil") { showingEditor = true }
                bookToggles
                Button("Rezept löschen", systemImage: "trash", role: .destructive) { confirmsDeletion = true }
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("Mehr")
            .accessibilityIdentifier("recipeDetail.menu")
        }
    }

    /// Bücher, die zum Rezept passen (siehe `RecipeBookScopes`).
    @ViewBuilder
    private var bookToggles: some View {
        let selectable = RecipeBookScopes.selectable(books, recipe: recipe.id, household: SharedRecipes.household(of:))
        if !selectable.isEmpty {
            let selected = Set(memberships.map(\.bookID))
            Section("In diesen Rezeptbüchern") {
                ForEach(selectable) { book in
                    Toggle(book.name, isOn: Binding(
                        get: { selected.contains(book.id) },
                        set: { RecipeStore.setMembership($0, of: recipe.id, in: book.id, context: modelContext) }
                    ))
                }
            }
        }
    }

    /// Schließt die Seite zuerst und löscht danach, damit sie beim Zurückgehen
    /// nicht leer wird.
    private func delete() {
        let (context, target) = (modelContext, recipe)
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            RecipeStore.delete(target, in: context)
        }
    }

    // MARK: - Kopf

    @ScaledMetric(relativeTo: .largeTitle) private var heroHeight: CGFloat = 190

    private var head: some View {
        Section {
            VStack(alignment: .leading, spacing: 0) {
                RecipeImageView(imageURL: recipe.imageURL, appearance: RecipeAppearance(recipe), plate: 104)
                    .frame(height: min(heroHeight, dynamicTypeSize.isAccessibilitySize ? 190 : 240))
                VStack(alignment: .leading, spacing: VitaSpacing.xxSmall) {
                    Text(recipe.title)
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(headFacts)
                        .foregroundStyle(VitaPalette.quietText)
                    actions
                        .padding(.top, VitaSpacing.medium)
                }
                .padding(VitaSpacing.large)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(VitaPalette.card)
        }
    }

    private var headFacts: String {
        recipe.category.isEmpty ? RecipeText.summary(recipe) : "\(RecipeText.summary(recipe)), \(recipe.category)"
    }

    private var actions: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: VitaSpacing.small)) : AnyLayout(HStackLayout(spacing: VitaSpacing.medium))
        return layout { actionItems }
    }

    @ViewBuilder
    private var actionItems: some View {
        Button { showingCookingMode = true } label: {
            actionLabel("Kochen", systemImage: "play.fill")
        }
        .buttonStyle(.vitaProminent)
        .controlSize(.large)
        .accessibilityHint("Zeigt das Rezept Schritt für Schritt")
        .accessibilityIdentifier("recipeDetail.cook")
        Button { showingPortions = true } label: {
            actionLabel("Gegessen", systemImage: "fork.knife")
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .accessibilityHint("Trägt Portionen bei den Mahlzeiten ein")
        .accessibilityIdentifier("recipeDetail.eaten")
    }

    /// Bei sehr großer Schrift gehört die Breite dem Wort.
    private func actionLabel(_ title: String, systemImage: String) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                Text(title)
            } else {
                Label(title, systemImage: systemImage)
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Zutaten

    @ViewBuilder
    private var ingredientSection: some View {
        Section {
            if ingredients.isEmpty {
                VitaEmptyRow(message: "Noch keine Zutaten", actionTitle: "Eintragen", tone: .food) { showingEditor = true }
            } else {
                servingsStepper
                ForEach(ingredients) { ingredientRow($0) }
                shoppingButton
            }
        } header: {
            VitaListTitle(title: "Zutaten")
        } footer: {
            if !ingredients.isEmpty {
                Text("Hake ab, was du schon hast. Es kommt dann nicht auf die Einkaufsliste.")
            }
        }
        .listRowBackground(VitaPalette.card)
    }

    private var servingsStepper: some View {
        Stepper(value: Binding(
            get: { servings },
            set: { newValue in withAnimation(.snappy) { chosenServings = newValue } }
        ), in: 1 ... max(50, baseServings)) {
            Text("Für \(RecipeText.servings(servings))")
                .fontWeight(.medium)
                .monospacedDigit()
        }
        .accessibilityLabel("Portionen")
        .accessibilityValue("\(servings)")
        .accessibilityIdentifier("recipeDetail.servings")
    }

    private func ingredientRow(_ ingredient: RecipeIngredient) -> some View {
        let isChecked = checkedIngredientIDs.contains(ingredient.id)
        let quantity = RecipeAmountScaler.quantityText(ingredient, from: baseServings, to: servings)
        return VitaCheckRow(
            title: ingredient.name,
            isDone: isChecked,
            spokenDetails: quantity,
            spokenState: isChecked ? "schon da" : "fehlt noch",
            hint: isChecked ? "Kommt wieder auf die Einkaufsliste" : "Merkt, dass du das schon hast"
        ) {
            withAnimation(.snappy) {
                if isChecked { checkedIngredientIDs.remove(ingredient.id) } else { checkedIngredientIDs.insert(ingredient.id) }
            }
        } details: {
            EmptyView()
        } trailing: {
            Text(quantity)
                .foregroundStyle(VitaPalette.quietText)
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .listRowInsets(.vertical, 2)
        .accessibilityIdentifier("recipeDetail.ingredient")
    }

    // MARK: - Einkaufsliste

    @ViewBuilder
    private var shoppingButton: some View {
        // Wieder von der Liste verschwunden: Die Zutat lässt sich erneut aufsetzen.
        let existing = Set(shoppingItems.map(\.id))
        let added = Set(addedItems.filter { existing.contains($0.value) }.keys)
        let missing = RecipeShopping.missing(ingredients, checked: checkedIngredientIDs, added: added)
        Group {
            if missing.isEmpty {
                Label(added.isEmpty ? "Alles schon da" : "Steht auf der Einkaufsliste", systemImage: "checkmark")
                    .foregroundStyle(VitaPalette.quietText)
            } else if shoppingLists.count > 1 {
                Menu {
                    Section("Auf welche Liste?") {
                        ForEach(shoppingLists) { list in
                            Button(list.name) { add(missing, to: list) }
                        }
                    }
                } label: {
                    shoppingLabel(missing.count)
                }
            } else {
                Button { add(missing, to: shoppingLists.first) } label: { shoppingLabel(missing.count) }
            }
        }
        .fontWeight(.medium)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityIdentifier("recipeDetail.shopping")
    }

    private func shoppingLabel(_ count: Int) -> some View {
        Label("\(RecipeText.ingredients(count)) auf die Einkaufsliste", systemImage: "cart.badge.plus")
            .foregroundStyle(.tint)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
    }

    private func add(_ missing: [RecipeIngredient], to list: ShoppingList?) {
        let context = modelContext
        guard let addition = RecipeShopping.add(
            missing, baseServings: baseServings, servings: servings, to: list, in: context
        ) else { return }
        for line in addition.lines { addedItems[line.ingredientID] = line.itemID }
        VitaUndoToast.shared.show(
            "\(RecipeText.ingredients(addition.lines.count)) auf „\(list?.name ?? "Einkaufsliste")“",
            systemImage: "cart.fill"
        ) { [$addedItems] in
            RecipeShopping.undo(addition, in: context)
            for line in addition.lines { $addedItems.wrappedValue[line.ingredientID] = nil }
        }
    }

    // MARK: - Zubereitung

    private var stepSection: some View {
        Section {
            if steps.isEmpty {
                VitaEmptyRow(message: "Noch keine Schritte", actionTitle: "Eintragen", tone: .food) { showingEditor = true }
            }
            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                // Bei sehr großer Schrift steht die Nummer über dem Text, damit er die volle Breite hat.
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: VitaSpacing.xxSmall))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 14))
                layout {
                    Text("\(index + 1)")
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(VitaTone.food.text)
                        .frame(minWidth: 18, alignment: .leading)
                        .accessibilityLabel("Schritt \(index + 1)")
                    VStack(alignment: .leading, spacing: VitaSpacing.xxSmall) {
                        Text(step.instruction)
                            .fixedSize(horizontal: false, vertical: true)
                        if step.durationSeconds > 0 {
                            HStack(spacing: VitaSpacing.xSmall) {
                                Image(systemName: "timer").accessibilityHidden(true)
                                Text(RecipeText.minutes(max(step.durationSeconds / 60, 1)))
                            }
                            .font(.footnote)
                            .foregroundStyle(VitaPalette.quietText)
                        }
                    }
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                }
                .padding(.vertical, VitaSpacing.xxSmall)
                .accessibilityElement(children: .combine)
            }
        } header: {
            VitaListTitle(title: "So geht es")
        }
        .listRowBackground(VitaPalette.card)
    }

    // MARK: - Nährwerte und Quelle

    /// Nährwerte pro Portion in den Bedeutungsfarben.
    private var nutritionSection: some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let layout = isLarge
            ? AnyLayout(VStackLayout(spacing: VitaSpacing.small)) : AnyLayout(HStackLayout(spacing: VitaSpacing.small))
        return Section {
            layout {
                nutrient(
                    isLarge ? VitaFormat.kcal(recipe.caloriesPerServing) : VitaFormat.number(recipe.caloriesPerServing),
                    isLarge ? "Kalorien" : "kcal", VitaPalette.calories
                )
                nutrient(VitaFormat.grams(recipe.proteinPerServing), "Eiweiß", VitaPalette.protein)
                nutrient(VitaFormat.grams(recipe.carbohydratesPerServing), "Kohlenhydrate", VitaPalette.carbohydrates)
                nutrient(VitaFormat.grams(recipe.fatPerServing), "Fett", VitaPalette.fat)
            }
        } header: {
            VitaListTitle(title: "Pro Portion")
        }
        .listRowBackground(VitaPalette.card)
    }

    @ViewBuilder
    private func nutrient(_ value: String, _ title: String, _ color: Color) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                // Große Schrift: Zeile mit Name links und Wert rechts statt vier Spalten.
                HStack(alignment: .firstTextBaseline) {
                    Text(title).foregroundStyle(VitaPalette.quietText)
                    Spacer(minLength: VitaSpacing.small)
                    Text(value).font(.headline.monospacedDigit()).foregroundStyle(color.vitaReadable)
                }
            } else {
                VStack(spacing: 2) {
                    Text(value).font(.headline.monospacedDigit()).foregroundStyle(color.vitaReadable)
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(VitaPalette.quietText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Woher das Rezept stammt, mit Verweis auf das Original.
    private func sourceLink(_ source: RecipeSource) -> some View {
        Link(destination: source.url) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Originalrezept öffnen")
                    Text(source.name)
                        .font(.footnote)
                        .foregroundStyle(VitaPalette.quietText)
                }
            } icon: {
                Image(systemName: "safari")
            }
            .frame(minHeight: 44)
        }
        .accessibilityHint("Öffnet das Originalrezept im Browser")
    }
}

/// Quelle eines Rezepts: Web-Adresse und kurzer Name (die Website ohne „www.“).
struct RecipeSource: Equatable {
    let url: URL
    let name: String

    init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = url.host(), !host.isEmpty else { return nil }
        self.url = url
        let lower = host.lowercased()
        name = lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
    }
}
