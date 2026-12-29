import XCTest

/// Rezepte mit Demodaten: finden, kochen, auf die Einkaufsliste setzen, Bücher.
@MainActor
final class RecipesUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
    }

    private func launch(_ arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["--disable-healthkit", "--uitest-in-memory", "--demo-recipes"] + arguments
        app.launch()
        app.tabBars.buttons["Rezepte"].tap()
        XCTAssertTrue(app.textFields["recipes.search"].waitForExistence(timeout: 5), app.debugDescription)
        return app
    }

    /// Öffnet ein Rezept über die Suche.
    private func open(_ title: String, in app: XCUIApplication) {
        let search = app.textFields["recipes.search"]
        search.tap()
        search.typeText(title)
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 3), app.debugDescription)
        card.tap()
        XCTAssertTrue(app.buttons["recipeDetail.cook"].waitForExistence(timeout: 5), app.debugDescription)
    }

    private func scroll(to element: XCUIElement, in app: XCUIApplication) {
        for _ in 0 ..< 6 where !(element.exists && element.isHittable) {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(element.isHittable, app.debugDescription)
    }

    func testSearchFindsIngredientsAndFilterOpens() {
        let app = launch()
        XCTAssertEqual(app.buttons.matching(identifier: "recipes.add").count, 1)
        XCTAssertTrue(app.buttons["recipes.idea.open"].exists)

        let search = app.textFields["recipes.search"]
        search.tap()
        search.typeText("Quark")
        XCTAssertTrue(app.staticTexts["1 Rezept"].waitForExistence(timeout: 3), app.debugDescription)
        app.buttons["recipes.resetFilters"].tap()

        app.buttons["recipes.view"].tap()
        app.buttons["recipes.filter"].tap()
        let show = app.buttons["recipeFilter.show"]
        XCTAssertTrue(show.waitForExistence(timeout: 3), app.debugDescription)
        show.tap()
        XCTAssertTrue(search.waitForExistence(timeout: 3))
    }

    /// Abgehakte Zutaten bleiben von der Einkaufsliste, „Rückgängig“ nimmt den Rest zurück.
    func testMissingIngredientsGoToTheShoppingListAndBack() {
        let app = launch()
        open("Rührei", in: app)
        let rows = app.descendants(matching: .any).matching(identifier: "recipeDetail.ingredient")
        scroll(to: rows.element(boundBy: 0), in: app)
        rows.element(boundBy: 0).tap()

        let shopping = app.buttons["recipeDetail.shopping"]
        scroll(to: shopping, in: app)
        XCTAssertEqual(shopping.label, "2 Zutaten auf die Einkaufsliste")
        shopping.tap()
        XCTAssertTrue(shopping.waitForNonExistence(timeout: 3), app.debugDescription)

        app.buttons["Rückgängig"].tap()
        XCTAssertTrue(shopping.waitForExistence(timeout: 3), app.debugDescription)
        app.tabBars.buttons["Einkauf"].tap()
        XCTAssertFalse(app.staticTexts["Butter"].waitForExistence(timeout: 1))
    }

    /// Die gewählten Portionen gelten auch im Kochmodus; Abschluss ohne Eintrag möglich.
    func testCookingUsesTheChosenServingsAndCanEndWithoutAnEntry() {
        let app = launch()
        open("Haferbrei", in: app)
        let stepper = app.steppers["recipeDetail.servings"]
        scroll(to: stepper, in: app)
        stepper.buttons.element(boundBy: 1).tap()
        let cook = app.buttons["recipeDetail.cook"]
        for _ in 0 ..< 4 where !(cook.exists && cook.isHittable) {
            app.swipeDown()
        }
        cook.tap()

        let next = app.buttons["cooking.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Zutaten für 2 Portionen"].exists
            || app.buttons["Zutaten für 2 Portionen"].exists, app.debugDescription)
        next.tap()
        next.tap()
        let skip = app.buttons["cookingCompletion.skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5), app.debugDescription)
        skip.tap()
        XCTAssertTrue(app.buttons["recipeDetail.cook"].waitForExistence(timeout: 5), app.debugDescription)
    }

    func testRecipeNeedsOnlyANameAndCanBeDeleted() {
        let app = launch()
        app.buttons["recipes.add"].tap()
        let name = app.textFields["recipeEditor.title"]
        XCTAssertTrue(name.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["Speichern"].isEnabled)
        name.tap()
        name.typeText("Testgericht")
        app.buttons["Speichern"].tap()
        XCTAssertTrue(app.buttons["Speichern"].waitForNonExistence(timeout: 5))

        open("Testgericht", in: app)
        app.buttons["recipeDetail.menu"].tap()
        app.buttons["Rezept löschen"].tap()
        let confirm = app.buttons["Löschen"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3), app.debugDescription)
        confirm.tap()
        XCTAssertTrue(app.staticTexts["0 Rezepte"].waitForExistence(timeout: 5), app.debugDescription)
    }

    func testDeletingABookLeadsBackToTheOverview() {
        let app = launch()
        let book = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Rezeptbuch Suppen'")).firstMatch
        for _ in 0 ..< 3 where !book.isHittable {
            app.descendants(matching: .any)["recipes.books"].firstMatch.swipeLeft()
        }
        book.tap()
        XCTAssertTrue(app.navigationBars["Suppen"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["recipeBook.menu"].tap()
        app.buttons["Buch löschen"].tap()
        app.alerts.buttons["Löschen"].firstMatch.tap()
        XCTAssertTrue(app.buttons["recipes.newBook"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(book.waitForNonExistence(timeout: 5), app.debugDescription)
    }
}
