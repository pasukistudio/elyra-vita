import PasukiUI
import SwiftData
import SwiftUI

struct RecipeDetailView: View {
    @Environment(\.elyraAccentColor) private var accentColor
    @ScaledMetric(relativeTo: .headline) private var stepBadgeSize: CGFloat = 30
    @Environment(\.modelContext) var modelContext
    @Environment(\.dismiss) var dismiss
    /// Der im Essen-Tab gewählte Tag; „Gegessen“ wird darauf gebucht.
    @Environment(\.bookingDay) var bookingDay
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Query(sort: \ShoppingList.updatedAt, order: .reverse) private var shoppingLists: [ShoppingList]
    let recipe: Recipe
    let ingredients: [RecipeIngredient]
    let steps: [RecipeStep]
    @State private var cookingModePresented = false
    @State var confirmationMessage: String?
    @State private var portionsSheetPresented = false
    @State private var editorPresented = false
    @State private var deleteConfirmationPresented = false

    @State private var displayedServings: Int?
    @State private var checkedIngredientIDs = Set<UUID>()

    private var servings: Int { displayedServings ?? max(recipe.servings, 1) }
    private var sortedIngredients: [RecipeIngredient] { ingredients.sorted { $0.position < $1.position } }
    private var sortedSteps: [RecipeStep] { steps.sorted { $0.position < $1.position } }
    private var hasNutrition: Bool {
        recipe.caloriesPerServing > 0 || recipe.proteinPerServing > 0
            || recipe.carbohydratesPerServing > 0 || recipe.fatPerServing > 0
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VitaSpacing.cards) {
                hero
                if !recipe.note.isEmpty {
                    Text(recipe.note)
                        .font(.body)
                        .vitaCard()
                }
                if hasNutrition { nutritionCard }
                actionButtons
                ingredientsCard
                stepsCard
                if let source = RecipeSource(recipe.sourceURL) {
                    sourceLink(source)
                }
            }
            .padding(.horizontal, VitaSpacing.page)
            .padding(.top, VitaSpacing.small)
            .padding(.bottom, VitaSpacing.xLarge)
        }
        .scrollIndicators(.hidden)
        .background(VitaPalette.background)
        .navigationTitle(recipe.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Bearbeiten", systemImage: "pencil") { editorPresented = true }
                    Button(
                        recipe.isFavorite ? "Aus Favoriten entfernen" : "Zu Favoriten",
                        systemImage: recipe.isFavorite ? "star.slash" : "star"
                    ) { toggleFavorite() }
                    Button("Löschen", systemImage: "trash", role: .destructive) {
                        deleteConfirmationPresented = true
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("Mehr")
                .accessibilityIdentifier("recipeDetail.menu")
            }
        }
        .sheet(isPresented: $portionsSheetPresented) {
            RecipePortionsSheet(recipeTitle: recipe.title, caloriesPerServing: recipe.caloriesPerServing, day: bookingDay ?? .now) {
                logAsEaten(portions: $0)
            }
        }
        .sheet(isPresented: $editorPresented) {
            RecipeEditorView(recipe: recipe, ingredients: ingredients, steps: steps)
        }
        .confirmationDialog("Rezept löschen?", isPresented: $deleteConfirmationPresented, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) { deleteRecipe() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("\"\(recipe.title)\" wird dauerhaft entfernt."
                + SharedRecipes.deletionNote(for: recipe.id, kind: "Das Rezept"))
        }
        .fullScreenCover(isPresented: $cookingModePresented) {
            CookingModeView(recipe: recipe, ingredients: ingredients, steps: steps)
        }
        .vitaMessageAlert("Rezept", message: $confirmationMessage)
    }

    // MARK: - Bausteine

    /// Bild mit Zeit, Portionen und Favorit darüber; bei sehr großer Schrift
    /// stehen die Angaben unter dem Bild, damit sie es nicht verdecken.
    @ViewBuilder
    private var hero: some View {
        let image = RecipeImageView(imageURL: recipe.imageURL, appearance: RecipeAppearance(recipe), symbolFont: .largeTitle)
            .frame(height: min(heroHeight, dynamicTypeSize.isAccessibilitySize ? 180 : 260))
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: VitaMetrics.cardRadius, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if recipe.isFavorite {
                    RecipeFavoriteBadge().padding(VitaSpacing.medium)
                }
            }
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: VitaSpacing.small) {
                image
                heroFacts
            }
        } else {
            image.overlay(alignment: .bottomLeading) { heroFacts.padding(VitaSpacing.medium) }
        }
    }

    @ScaledMetric(relativeTo: .largeTitle) private var heroHeight: CGFloat = 180

    @ViewBuilder
    private var heroFacts: some View {
        let facts = heroFactItems
        if !facts.isEmpty {
            VitaFlowLayout(spacing: VitaSpacing.xSmall) {
                ForEach(facts, id: \.title) { fact in
                    Label(fact.title, systemImage: fact.symbol)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, VitaSpacing.small + 2)
                        .padding(.vertical, VitaSpacing.xSmall)
                        .background(.regularMaterial, in: Capsule())
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var heroFactItems: [(title: String, symbol: String)] {
        var items: [(title: String, symbol: String)] = []
        if recipe.prepMinutes > 0 { items.append(("\(recipe.prepMinutes) Min.", "clock")) }
        items.append((recipe.servings == 1 ? "1 Portion" : "\(recipe.servings) Portionen", "person.2"))
        if !recipe.category.isEmpty { items.append((recipe.category, "tag")) }
        return items
    }

    /// Nährwerte pro Portion in den Bedeutungsfarben.
    private var nutritionCard: some View {
        VStack(alignment: .leading, spacing: VitaSpacing.medium) {
            VitaSectionHeader(title: "Pro Portion", systemImage: "flame.fill", color: VitaPalette.calories)
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: VitaSpacing.small) { nutritionValues }
            } else {
                HStack(spacing: VitaSpacing.small) { nutritionValues }
            }
        }
        .vitaCard()
    }

    @ViewBuilder
    private var nutritionValues: some View {
        nutrient(
            dynamicTypeSize.isAccessibilitySize
                ? VitaFormat.kcal(recipe.caloriesPerServing)
                : VitaFormat.number(recipe.caloriesPerServing),
            dynamicTypeSize.isAccessibilitySize ? "Kalorien" : "kcal",
            VitaPalette.calories
        )
        nutrient(VitaFormat.grams(recipe.proteinPerServing), "Eiweiß", VitaPalette.protein)
        nutrient(VitaFormat.grams(recipe.carbohydratesPerServing), "Kohlenhydrate", VitaPalette.carbohydrates)
        nutrient(VitaFormat.grams(recipe.fatPerServing), "Fett", VitaPalette.fat)
    }

    /// Woher das Rezept stammt, mit Verweis auf das Original.
    private func sourceLink(_ source: RecipeSource) -> some View {
        Link(destination: source.url) {
            Label {
                VStack(alignment: .leading, spacing: VitaSpacing.xxSmall) {
                    Text("Quelle: \(source.name)")
                    Text("Originalrezept öffnen")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "safari")
            }
            .font(.subheadline)
        }
        .padding(.horizontal, VitaSpacing.xxSmall)
        .accessibilityHint("Öffnet das Originalrezept im Browser")
    }

    @ViewBuilder
    private func nutrient(_ value: String, _ title: String, _ color: Color) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            // Große Schrift: Zeile mit Name links und Wert rechts statt vier Spalten.
            HStack(alignment: .firstTextBaseline) {
                Text(title).foregroundStyle(.secondary)
                Spacer(minLength: VitaSpacing.small)
                Text(value)
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(color.vitaReadable)
            }
            .accessibilityElement(children: .combine)
        } else {
            nutrientColumn(value, title, color)
        }
    }

    private func nutrientColumn(_ value: String, _ title: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(color.vitaReadable)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var actionButtons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: VitaSpacing.medium) { actionButtonItems }
            VStack(spacing: VitaSpacing.small) { actionButtonItems }
        }
    }

    @ViewBuilder
    private var actionButtonItems: some View {
        Button { cookingModePresented = true } label: {
            Label("Kochen", systemImage: "play.fill")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.vitaProminent)
        .controlSize(.large)
        .accessibilityHint("Startet den Kochmodus Schritt für Schritt")
        .accessibilityIdentifier("recipeDetail.cook")
        Button { portionsSheetPresented = true } label: {
            Label("Gegessen", systemImage: "fork.knife")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .accessibilityIdentifier("recipeDetail.eaten")
    }

    private var ingredientsCard: some View {
        VStack(alignment: .leading, spacing: VitaSpacing.small) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    ingredientsTitle
                    Spacer(minLength: VitaSpacing.small)
                    servingsStepper
                }
                VStack(alignment: .leading, spacing: VitaSpacing.small) {
                    ingredientsTitle
                    servingsStepper
                }
            }
            if sortedIngredients.isEmpty {
                Text("Keine Zutaten hinterlegt.")
                    .foregroundStyle(.secondary)
            }
            ForEach(sortedIngredients) { ingredient in
                ingredientRow(ingredient)
                if ingredient.id != sortedIngredients.last?.id {
                    Divider().padding(.leading, 44)
                }
            }
            Menu {
                if shoppingLists.isEmpty {
                    Button("Neue Liste anlegen") { addIngredientsToNewList() }
                } else {
                    ForEach(shoppingLists) { list in
                        Button(list.name) { addIngredients(to: list) }
                    }
                }
            } label: {
                Label("Zur Einkaufsliste", systemImage: "cart.badge.plus")
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            }
            .foregroundStyle(accentColor)
            .disabled(sortedIngredients.isEmpty)
        }
        .vitaCard()
    }

    private var ingredientsTitle: some View {
        Text("Zutaten")
            .font(.vitaCardTitle)
    }

    private var servingsStepper: some View {
        Stepper(value: Binding(
            get: { servings },
            set: { newValue in withAnimation(.snappy) { displayedServings = newValue } }
        ), in: 1 ... 50) {
            Text(servings == 1 ? "1 Portion" : "\(servings) Portionen")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .fixedSize()
        .accessibilityLabel("Portionen")
        .accessibilityValue("\(servings)")
        .accessibilityIdentifier("recipeDetail.servings")
    }

    private func ingredientRow(_ ingredient: RecipeIngredient) -> some View {
        let checked = checkedIngredientIDs.contains(ingredient.id)
        let amount = RecipeAmountScaler.scale(ingredient.amount, from: recipe.servings, to: servings)
        let quantity = [amount, ingredient.unit].filter { !$0.isEmpty }.joined(separator: " ")
        return Button {
            withAnimation(.snappy) {
                if checked { checkedIngredientIDs.remove(ingredient.id) } else { checkedIngredientIDs.insert(ingredient.id) }
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: VitaSpacing.medium) {
                VitaCheckmark(isOn: checked, offStyle: AnyShapeStyle(Color.secondary.opacity(0.6)))
                    .font(.title3)
                    .frame(width: 32)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        ingredientName(ingredient, checked: checked)
                        Spacer(minLength: VitaSpacing.small)
                        quantityText(quantity)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        ingredientName(ingredient, checked: checked)
                        quantityText(quantity)
                    }
                }
            }
            .padding(.vertical, VitaSpacing.xSmall)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(checked ? "Abgehakt" : "")
    }

    private func ingredientName(_ ingredient: RecipeIngredient, checked: Bool) -> some View {
        Text(ingredient.name)
            .strikethrough(checked)
            .foregroundStyle(checked ? .secondary : .primary)
            .multilineTextAlignment(.leading)
    }

    private func quantityText(_ quantity: String) -> some View {
        Text(quantity)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .contentTransition(.numericText())
    }

    private var stepsCard: some View {
        VStack(alignment: .leading, spacing: VitaSpacing.medium) {
            Text("Zubereitung").font(.vitaCardTitle)
            if sortedSteps.isEmpty {
                Text("Keine Zubereitungsschritte hinterlegt.")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(sortedSteps.enumerated()), id: \.element.id) { index, step in
                // Bei sehr großer Schrift steht die Nummer über dem Text, damit er die volle Breite hat.
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: VitaSpacing.small))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: VitaSpacing.medium))
                layout {
                    Text("\(index + 1)")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(RecipeAppearance(recipe).color.vitaSymbolFill.vitaOnColor)
                        .frame(width: min(stepBadgeSize, 56), height: min(stepBadgeSize, 56))
                        .background(RecipeAppearance(recipe).color.vitaSymbolFill, in: Circle())
                        .accessibilityLabel("Schritt \(index + 1)")
                    VStack(alignment: .leading, spacing: VitaSpacing.xxSmall) {
                        Text(step.instruction)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if step.durationSeconds > 0 {
                            Label("\(max(step.durationSeconds / 60, 1)) Min. Timer", systemImage: "timer")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .vitaCard()
    }

    private func addIngredientsToNewList() {
        let list = ShoppingList(name: "Rezeptzutaten")
        modelContext.insert(list)
        addIngredients(to: list)
    }

    private func addIngredients(to list: ShoppingList) {
        for ingredient in ingredients {
            let name = ingredient.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            let unit = ingredient.unit.isEmpty ? "Stück" : ingredient.unit
            let amount = RecipeAmountScaler.quantity(ingredient.amount, from: recipe.servings, to: servings)
            ShoppingListEditing.add(name: name, quantity: amount, unit: unit, to: list.id, in: modelContext)
        }
        list.updatedAt = .now
        if PersistenceErrorReporter.save(modelContext, operation: "Rezeptzutaten zur Einkaufsliste hinzufügen") {
            confirmationMessage = "Die Zutaten wurden zur Liste „\(list.name)“ hinzugefügt."
        }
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
