import XCTest

/// Die Tastatur muss sich überall gleich schließen lassen.
final class KeyboardDismissalUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func openWaterSheetAndFocusField() -> (XCUIApplication, XCUIElement) {
        let app = XCUIApplication()
        app.launchArguments.append("--disable-healthkit")
        app.launch()

        let captureTab = app.tabBars.buttons["Erfassen"]
        XCTAssertTrue(captureTab.waitForExistence(timeout: 3))
        captureTab.tap()
        let water = app.buttons["capture.water"]
        XCTAssertTrue(water.waitForExistence(timeout: 3), app.debugDescription)
        water.tap()

        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3), app.debugDescription)
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3), "Tastatur muss erscheinen")
        return (app, field)
    }

    @MainActor
    func testTapOutsideClosesTheKeyboard() {
        let (app, _) = openWaterSheetAndFocusField()

        // Ein Tipp auf freie Fläche des Dialogs (Titelleiste).
        app.navigationBars.firstMatch.tap()

        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: app.keyboards.firstMatch)
        waitForExpectations(timeout: 3)
    }

    @MainActor
    func testReturnClosesTheKeyboard() {
        let (app, field) = openWaterSheetAndFocusField()
        field.typeText("\n")

        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: app.keyboards.firstMatch)
        waitForExpectations(timeout: 3)
    }

    @MainActor
    func testTappingTheFieldAgainKeepsTheKeyboard() {
        let (app, field) = openWaterSheetAndFocusField()
        field.tap()
        sleep(1)
        XCTAssertTrue(app.keyboards.firstMatch.exists, "Tipp ins Feld darf die Tastatur nicht schließen")
    }
}

// MARK: - Planung

extension KeyboardDismissalUITests {
    @MainActor
    func testTapOutsideClosesTheKeyboardInTheShoppingList() {
        let app = XCUIApplication()
        app.launchArguments.append("--disable-healthkit")
        app.launch()

        app.tabBars.buttons["Planen"].tap()
        app.buttons["Einkauf"].tap()
        let newList = app.buttons["Neue Einkaufsliste"]
        XCTAssertTrue(newList.waitForExistence(timeout: 3),
                      "Knöpfe: \(app.buttons.allElementsBoundByIndex.map { "\($0.identifier)|\($0.label)" })")
        newList.tap()

        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText("Test")
        app.buttons["Speichern"].tap()

        let quickAdd = app.textFields["Neuer Artikel, z. B. 500 g Tomaten"].firstMatch
        XCTAssertTrue(quickAdd.waitForExistence(timeout: 3), app.debugDescription)
        quickAdd.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))

        // Tipp auf freie Fläche weiter unten (kein Eingabefeld, kein Knopf).
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()

        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: app.keyboards.firstMatch)
        waitForExpectations(timeout: 3)
    }
}
