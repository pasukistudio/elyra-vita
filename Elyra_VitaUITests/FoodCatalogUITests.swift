import XCTest

/// Grundkatalog in der Suche und die Namensnennung im Profil.
final class FoodCatalogUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["--disable-healthkit", "--uitest-in-memory"]
        app.launch()
        return app
    }

    @MainActor
    private func keepScreenshot(of app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testSearchFindsBasicFoods() {
        let app = launch()
        let meal = app.buttons["overview.addMeal.breakfast"]
        XCTAssertTrue(meal.waitForExistence(timeout: 3), app.debugDescription)
        meal.tap()

        let search = app.textFields["addFood.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 3), app.debugDescription)
        search.tap()
        // Die Treffer stehen ohne Scrollen direkt unter der Suche.
        search.typeText("Apfel\n")

        let result = app.staticTexts["Apfel roh"]
        XCTAssertTrue(result.waitForExistence(timeout: 5), app.debugDescription)
        keepScreenshot(of: app, named: "suche")
    }

    /// Bei offener Tastatur wählt ein Tipp auf den ersten Treffer ihn auch aus.
    @MainActor
    func testResultIsTappableAboveTheKeyboard() {
        let app = launch()
        let meal = app.buttons["overview.addMeal.breakfast"]
        XCTAssertTrue(meal.waitForExistence(timeout: 3), app.debugDescription)
        meal.tap()
        let search = app.textFields["addFood.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 3), app.debugDescription)
        search.tap()
        search.typeText("Apfel")
        XCTAssertTrue(app.staticTexts["Apfel roh"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        app.staticTexts["Apfel roh"].tap()
        XCTAssertTrue(app.textFields["Menge"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(app.buttons["Speichern"].isEnabled)
    }

    @MainActor
    func testDataSourcesNameTheBLS() {
        let app = launch()
        let profile = app.buttons["toolbar.profile"].firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 3), app.debugDescription)
        profile.tap()

        let row = app.buttons["settings.dataSources"]
        for _ in 0 ..< 6 where !row.exists || !row.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(row.waitForExistence(timeout: 3), app.debugDescription)
        row.tap()

        XCTAssertTrue(app.staticTexts["dataSources.bls"].waitForExistence(timeout: 3), app.debugDescription)
        keepScreenshot(of: app, named: "datenquellen")
    }
}
