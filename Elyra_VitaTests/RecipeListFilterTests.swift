import XCTest
@testable import Elyra_Vita

/// Suche, Buch/Favoriten, Filter-Sheet und Sortierung der Rezepte-Liste.
@MainActor
final class RecipeListFilterTests: XCTestCase {
    private let curry = UUID()
    private let oats = UUID()
    private let soup = UUID()
    private let salad = UUID()

    private var items: [RecipeListFilter.Item] {
        let now = Date()
        return [
            .init(id: curry, title: "Linsen-Curry", prepMinutes: 30, calories: 540, isFavorite: true,
                  updatedAt: now, ingredientNames: ["Rote Linsen", "Kokosmilch", "Spinat"]),
            .init(id: oats, title: "Overnight Oats", prepMinutes: 5, calories: 380, isFavorite: false,
                  updatedAt: now.addingTimeInterval(-60), ingredientNames: ["Haferflocken", "Milch", "Banane"]),
            .init(id: soup, title: "Tomatensuppe", prepMinutes: 25, calories: 210, isFavorite: true,
                  updatedAt: now.addingTimeInterval(-120), ingredientNames: ["Tomaten", "Zwiebeln"]),
            .init(id: salad, title: "Blattsalat", prepMinutes: 0, calories: 0, isFavorite: false,
                  updatedAt: now.addingTimeInterval(-180), ingredientNames: ["Kopfsalat", "Zwiebeln"]),
        ]
    }

    // MARK: - Suche und Auswahl

    func testWithoutFiltersAllRecipesAppearNewestFirst() {
        XCTAssertEqual(RecipeListFilter().apply(to: items), [curry, oats, soup, salad])
    }

    func testSearchMatchesTitleAndIngredients() {
        XCTAssertEqual(RecipeListFilter(searchText: "suppe").apply(to: items), [soup])
        XCTAssertEqual(RecipeListFilter(searchText: "  kokos ").apply(to: items), [curry])
        XCTAssertEqual(RecipeListFilter(searchText: "zwiebel").apply(to: items), [soup, salad])
    }

    func testFavoritesChipShowsOnlyFavorites() {
        XCTAssertEqual(RecipeListFilter(collection: .favorites).apply(to: items), [curry, soup])
    }

    func testBookChipShowsOnlyRecipesInBook() {
        let filter = RecipeListFilter(collection: .book(UUID()))
        XCTAssertEqual(filter.apply(to: items, bookRecipeIDs: [oats, salad]), [oats, salad])
        XCTAssertEqual(filter.apply(to: items, bookRecipeIDs: []), [])
    }

    // MARK: - Filter-Sheet

    func testIngredientFilterAnyOrAll() {
        var details = RecipeDetailFilter(ingredientText: "Spinat, Tomaten")
        XCTAssertEqual(RecipeListFilter(details: details).apply(to: items), [curry, soup])

        details.matchAllIngredients = true
        XCTAssertEqual(RecipeListFilter(details: details).apply(to: items), [])

        details.ingredientText = "Tomaten, Zwiebel"
        XCTAssertEqual(RecipeListFilter(details: details).apply(to: items), [soup])
    }

    func testTimeFilterHidesSlowAndUnknownRecipes() {
        let details = RecipeDetailFilter(maximumMinutes: 15)
        XCTAssertEqual(RecipeListFilter(details: details).apply(to: items), [oats])
    }

    func testCalorieFilterHidesRecipesWithoutCalories() {
        let details = RecipeDetailFilter(maximumCalories: 400)
        XCTAssertEqual(RecipeListFilter(details: details).apply(to: items), [oats, soup])
    }

    func testFiltersCombineWithSearchAndCollection() {
        let filter = RecipeListFilter(
            searchText: "Tomate",
            collection: .favorites,
            details: RecipeDetailFilter(maximumMinutes: 30)
        )
        XCTAssertEqual(filter.apply(to: items), [soup])
    }

    func testActiveCountAndReset() {
        var details = RecipeDetailFilter(ingredientText: " , ", maximumMinutes: 30)
        XCTAssertEqual(details.activeCount, 1, "Leere Zutatenliste zählt nicht")
        details.ingredientText = "Reis"
        details.maximumCalories = 500
        XCTAssertEqual(details.activeCount, 3)
        XCTAssertTrue(details.isActive)
        details.reset()
        XCTAssertFalse(details.isActive)
        XCTAssertEqual(details, RecipeDetailFilter())
    }

    // MARK: - Sortierung

    func testSortByTitle() {
        XCTAssertEqual(RecipeListFilter(sort: .title).apply(to: items), [salad, curry, oats, soup])
    }

    func testSortByTimePutsUnknownTimeLast() {
        XCTAssertEqual(RecipeListFilter(sort: .time).apply(to: items), [oats, soup, curry, salad])
    }

    func testSortByCaloriesPutsUnknownCaloriesLast() {
        XCTAssertEqual(RecipeListFilter(sort: .calories).apply(to: items), [soup, oats, curry, salad])
    }

    func testEverySortHasATitle() {
        for sort in RecipeSort.allCases {
            XCTAssertFalse(sort.title.isEmpty)
        }
    }
}

/// Umrechnung der Zutatenmengen im Rezeptdetail.
@MainActor
final class RecipeAmountScalerTests: XCTestCase {
    func testScalesPlainNumbers() {
        XCTAssertEqual(RecipeAmountScaler.scale("200", from: 2, to: 4), "400")
        XCTAssertEqual(RecipeAmountScaler.scale("1,5", from: 2, to: 4), "3")
        XCTAssertEqual(RecipeAmountScaler.scale("1.5", from: 2, to: 1), "0,75")
        XCTAssertEqual(RecipeAmountScaler.scale("3", from: 2, to: 1), "1,5")
    }

    func testScalesFractions() {
        XCTAssertEqual(RecipeAmountScaler.scale("1/2", from: 2, to: 4), "1")
        XCTAssertEqual(RecipeAmountScaler.scale("1 1/2", from: 1, to: 2), "3")
        XCTAssertEqual(RecipeAmountScaler.scale("½", from: 1, to: 3), "1,5")
    }

    /// „1.000“ ist tausend, nicht eins: Anzeige und Einkaufsliste stimmen überein.
    func testReadsThousandsSeparator() {
        XCTAssertEqual(RecipeAmountScaler.scale("1.000", from: 2, to: 4), "2.000")
        XCTAssertEqual(RecipeAmountScaler.scale("1.250", from: 1, to: 2), "2.500")
        XCTAssertEqual(RecipeAmountScaler.scale("1.000,5", from: 1, to: 2), "2.001")
        XCTAssertEqual(RecipeAmountScaler.scale("0.500", from: 1, to: 2), "1")
        XCTAssertEqual(RecipeAmountScaler.quantity("1.000", from: 2, to: 4), 2000)
    }

    func testRoundsLargeAmountsToWholeNumbers() {
        XCTAssertEqual(RecipeAmountScaler.scale("250", from: 3, to: 2), "167")
    }

    func testKeepsTextAndRanges() {
        XCTAssertEqual(RecipeAmountScaler.scale("etwas", from: 2, to: 4), "etwas")
        XCTAssertEqual(RecipeAmountScaler.scale("2-3", from: 2, to: 4), "2-3")
        XCTAssertEqual(RecipeAmountScaler.scale("", from: 2, to: 4), "")
        XCTAssertEqual(RecipeAmountScaler.scale("inf", from: 2, to: 4), "inf")
        XCTAssertEqual(RecipeAmountScaler.scale("1e3", from: 2, to: 4), "1e3")
    }

    func testSameServingsKeepsOriginalText() {
        XCTAssertEqual(RecipeAmountScaler.scale("1,50", from: 2, to: 2), "1,50")
        XCTAssertEqual(RecipeAmountScaler.scale("200", from: 0, to: 2), "200")
    }

    /// Kochmodus und Rezept zeigen dieselbe umgerechnete Menge.
    func testQuantityTextFollowsTheChosenServings() {
        let flour = RecipeIngredient(recipeID: UUID(), name: "Mehl", amount: "200", unit: "g")
        XCTAssertEqual(RecipeAmountScaler.quantityText(flour, from: 2, to: 4), "400 g")
        XCTAssertEqual(RecipeAmountScaler.quantityText(flour, from: 2, to: 2), "200 g")
        let salt = RecipeIngredient(recipeID: UUID(), name: "Salz")
        XCTAssertEqual(RecipeAmountScaler.quantityText(salt, from: 2, to: 4), "")
    }
}
