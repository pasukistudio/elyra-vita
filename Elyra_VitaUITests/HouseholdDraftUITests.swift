import XCTest

final class HouseholdDraftUITests: XCTestCase {
    /// Neue Aufgabe in einer Punkte-Liste: Der Editor muss offen bleiben und
    /// „Speichern“ die Aufgabe anlegen.
    @MainActor
    func testNewChoreFromTasksTabKeepsEditorOpen() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--uitest-in-memory", "--disable-healthkit", "--demo-household-points"]
        app.launch()

        app.tabBars.buttons["Aufgaben"].tap()

        let field = app.textFields["Neue Aufgabe"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Fenster putzen")
        app.buttons["Aufgabe zu Haushalt hinzufügen"].tap()

        var save = app.buttons["Anlegen"]
        XCTAssertTrue(save.waitForExistence(timeout: 5), "Editor geht nicht auf")
        _ = app.buttons["egal"].waitForExistence(timeout: 3)
        XCTAssertTrue(save.exists, "Editor geht von selbst wieder zu")
        save.tap()

        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fenster putzen'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Aufgabe fehlt")

        // Bearbeiten: dasselbe Blatt muss auch hier offen bleiben.
        row.press(forDuration: 1.2)
        app.buttons["Bearbeiten"].firstMatch.tap()
        save = app.buttons["Speichern"]
        XCTAssertTrue(save.waitForExistence(timeout: 5), "Bearbeiten geht nicht auf")
        _ = app.buttons["egal"].waitForExistence(timeout: 3)
        XCTAssertTrue(save.exists, "Bearbeiten geht von selbst wieder zu")
        app.buttons["Abbrechen"].tap()
    }
}
