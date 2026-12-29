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

    /// Symbol und Farbe einer neuen Aufgabe: erst automatisch, dann gewählt,
    /// beim Bearbeiten noch da und wieder auf automatisch zu stellen.
    @MainActor
    func testTaskKeepsChosenSymbolAndColor() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--uitest-in-memory", "--disable-healthkit", "--demo-household-points"]
        app.launch()
        app.tabBars.buttons["Aufgaben"].tap()

        let field = app.textFields["Neue Aufgabe"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Aquarium putzen")
        app.buttons["Aufgabe zu Haushalt hinzufügen"].tap()
        XCTAssertTrue(app.buttons["Anlegen"].waitForExistence(timeout: 5))

        let automaticColor = app.buttons["task.color.automatic"], automaticSymbol = app.buttons["task.symbol.automatic"]
        reveal(automaticColor, in: app)
        XCTAssertTrue(automaticColor.isSelected)
        let teal = app.buttons["Türkis"]
        reveal(teal, in: app)
        teal.tap()
        XCTAssertTrue(teal.isSelected)
        XCTAssertFalse(automaticColor.isSelected)
        reveal(automaticSymbol, in: app)
        XCTAssertTrue(automaticSymbol.isSelected)
        let more = app.buttons["task.symbols.more"]
        reveal(more, in: app)
        more.tap()
        let fish = app.buttons["Fisch"]
        reveal(fish, in: app)
        fish.tap()
        XCTAssertTrue(fish.isSelected)
        app.buttons["Anlegen"].tap()

        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Aquarium putzen'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Aufgabe fehlt")
        row.press(forDuration: 1.2)
        app.buttons["Bearbeiten"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Speichern"].waitForExistence(timeout: 5))
        reveal(teal, in: app)
        XCTAssertTrue(teal.isSelected, "Farbe nicht gespeichert")
        // Ein seltenes Symbol steht ohne „Mehr Symbole“ da.
        reveal(fish, in: app)
        XCTAssertTrue(fish.isSelected, "Symbol nicht gespeichert")
        for _ in 0 ..< 4 where !automaticSymbol.isHittable { app.swipeDown(velocity: .slow) }
        automaticSymbol.tap()
        XCTAssertTrue(automaticSymbol.isSelected)
        app.buttons["Speichern"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
    }

    /// Scrollt im Blatt nach unten, bis das Element frei steht.
    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0 ..< 12 where !(element.exists && element.isHittable && element.frame.maxY < app.frame.maxY - 60) {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(element.exists && element.isHittable, app.debugDescription)
    }
}
