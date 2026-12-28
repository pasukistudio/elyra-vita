import XCTest

/// Der Scanner muss auch ohne Kamera (Simulator, verweigerte Erlaubnis) bedienbar bleiben.
final class BarcodeScannerUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testManualBarcodeEntryWorksWithoutCamera() {
        let app = XCUIApplication()
        app.launchArguments += ["--disable-healthkit", "--uitest-in-memory"]
        app.launch()

        let meals = app.buttons["overview.meals"]
        XCTAssertTrue(meals.waitForExistence(timeout: 3), app.debugDescription)
        meals.tap()
        let scan = app.buttons["nutrition.scan"]
        XCTAssertTrue(scan.waitForExistence(timeout: 3), app.debugDescription)
        scan.tap()

        XCTAssertTrue(app.buttons["scanner.close"].waitForExistence(timeout: 5), app.debugDescription)
        let manual = app.buttons["scanner.manual"]
        XCTAssertTrue(manual.waitForExistence(timeout: 5), app.debugDescription)
        manual.tap()

        let field = app.textFields["scanner.manualField"]
        XCTAssertTrue(field.waitForExistence(timeout: 3), app.debugDescription)
        let submit = app.buttons["scanner.manualSubmit"]
        XCTAssertTrue(submit.exists)
        XCTAssertFalse(submit.isEnabled, "Ohne Eingabe darf nicht gesucht werden")

        field.typeText("123")
        XCTAssertFalse(submit.isEnabled, "Zu kurze Barcodes werden nicht angenommen")
        field.typeText("45678")
        XCTAssertTrue(submit.isEnabled)

        // Nicht absenden: Das würde Open Food Facts abfragen.
        app.navigationBars["Barcode"].buttons["Abbrechen"].tap()
        XCTAssertTrue(app.buttons["scanner.close"].waitForExistence(timeout: 3))
        app.buttons["scanner.close"].tap()
    }
}
