import XCTest

/// Alles, was es zum Eintragen und Anlegen gibt, muss von den fünf Tabs aus
/// erreichbar sein, auch wenn Karten ausgeblendet sind oder eine Liste offen ist.
final class TabNavigationUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: - Eintragen auf Heute

    /// Mahlzeit, Wasser und Gewicht öffnen ihren Dialog, auch mehrmals.
    @MainActor
    func testEveryEntryOpensFromToday() {
        let app = launch()
        for _ in 1 ... 2 {
            for (button, title) in [("Mahlzeit erfassen", "Mahlzeit"), ("Andere Wassermenge", "Wasser"), ("Gewicht erfassen", "Gewicht")] {
                tapAfterScrolling(app.buttons[button], in: app)
                let bar = app.navigationBars[title]
                XCTAssertTrue(bar.waitForExistence(timeout: 4), "\(title) nicht offen")
                closeSheet(app, bar: bar)
            }
        }
    }

    /// Scanner, Favoriten und eigene Lebensmittel liegen auf der Seite „Mahlzeiten“.
    @MainActor
    func testMealsPageOffersScannerAndLibraries() {
        let app = launch()
        app.buttons["overview.meals"].tap()
        XCTAssertTrue(app.navigationBars["Mahlzeiten"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(app.buttons["toolbar.calendar"].exists)

        app.buttons["nutrition.scan"].tap()
        XCTAssertTrue(app.buttons["scanner.close"].waitForExistence(timeout: 5), "Scanner nicht offen")
        app.buttons["scanner.close"].tap()
        // Ohne Treffer bleibt der Dialog „Mahlzeit“ darunter offen.
        let meal = app.navigationBars["Mahlzeit"]
        XCTAssertTrue(meal.waitForExistence(timeout: 3), "Mahlzeit nach dem Scanner fehlt")
        closeSheet(app, bar: meal)

        for library in ["nutrition.favorites", "nutrition.customFoods"] {
            tapAfterScrolling(app.buttons[library], in: app)
            XCTAssertTrue(app.navigationBars["Mahlzeiten"].waitForNonExistence(timeout: 3), "\(library) öffnet nicht")
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Mahlzeiten"].waitForExistence(timeout: 3), "Zurück von \(library)")
        }
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["overview.meals"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testHistoryOpensFromToday() {
        let app = launch()
        app.buttons["toolbar.history"].tap()
        XCTAssertTrue(app.navigationBars["Verlauf"].waitForExistence(timeout: 3), app.debugDescription)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["toolbar.history"].waitForExistence(timeout: 3))
    }

    /// Wer Karten ausblendet, kommt trotzdem zu Mahlzeiten, Wasser und Gewicht.
    @MainActor
    func testHiddenCardsKeepTheirEntries() {
        let app = launch()
        tapAfterScrolling(app.buttons["overview.customizeCards"], in: app)
        for card in ["calories", "water", "weight"] {
            let toggle = app.switches["todayCards.toggle.\(card)"]
            XCTAssertTrue(toggle.waitForExistence(timeout: 3), app.debugDescription)
            if toggle.value as? String == "1" { toggle.switches.firstMatch.tap() }
        }
        // Die Kartenwahl bleibt auf dem Gerät gespeichert, auch nach einem Fehlschlag zurücksetzen.
        addTeardownBlock { @MainActor in
            let app = self.launch()
            self.tapAfterScrolling(app.buttons["overview.customizeCards"], in: app)
            self.tapAfterScrolling(app.buttons["todayCards.reset"], in: app)
            app.buttons["todayCards.done"].tap()
        }
        app.buttons["todayCards.done"].tap()

        for (button, title) in [("Wasser eintragen", "Wasser"), ("Gewicht eintragen", "Gewicht")] {
            tapAfterScrolling(app.buttons[button], in: app)
            let bar = app.navigationBars[title]
            XCTAssertTrue(bar.waitForExistence(timeout: 4), "\(title) nicht offen")
            closeSheet(app, bar: bar)
        }
        tapAfterScrolling(app.buttons["overview.hidden.meals"], in: app)
        XCTAssertTrue(app.navigationBars["Mahlzeiten"].waitForExistence(timeout: 3))
    }

    /// „Rückgängig“ bleibt stehen, auch wenn andere Tabs schon geöffnet waren.
    @MainActor
    func testUndoStaysAfterVisitingOtherTabs() {
        let app = launch()
        for title in ["Gewohnheiten", "Aufgaben", "Rezepte", "Einkauf", "Heute"] {
            app.tabBars.buttons[title].tap()
        }
        let water = app.buttons.matching(NSPredicate(format: "label ENDSWITH 'Wasser hinzufügen'")).firstMatch
        tapAfterScrolling(water, in: app)
        let undo = app.buttons["undoToast.undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 2), "Rückgängig fehlt")
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Wasser' AND label CONTAINS '0 / '")).firstMatch
            .waitForExistence(timeout: 3), app.debugDescription)
    }

    // MARK: - Anlegen in den Tabs

    @MainActor
    func testNewHabitOpensFromItsTab() {
        let app = launch()
        app.tabBars.buttons["Gewohnheiten"].tap()
        XCTAssertTrue(app.staticTexts["Noch keine Gewohnheit"].waitForExistence(timeout: 3))
        app.buttons["toolbar.habits.add"].tap()
        let editor = app.navigationBars["Gewohnheit"]
        XCTAssertTrue(editor.waitForExistence(timeout: 4), "Editor nicht offen")
        closeSheet(app, bar: editor)
    }

    /// Eine offene Liste bleibt beim Tabwechsel offen, die anderen Tabs stört sie nicht.
    @MainActor
    func testOpenListsStayInTheirTab() {
        let app = launch()
        app.tabBars.buttons["Einkauf"].tap()
        app.buttons["toolbar.shopping.add"].tap()
        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText("Wocheneinkauf")
        app.buttons["Speichern"].tap()
        openList(named: "Wocheneinkauf", in: app)

        app.tabBars.buttons["Aufgaben"].tap()
        openList(named: "Haushalt", in: app)

        app.tabBars.buttons["Gewohnheiten"].tap()
        XCTAssertTrue(app.navigationBars["Gewohnheiten"].waitForExistence(timeout: 3))
        app.tabBars.buttons["Einkauf"].tap()
        XCTAssertTrue(app.navigationBars["Wocheneinkauf"].waitForExistence(timeout: 3))
        app.tabBars.buttons["Aufgaben"].tap()
        XCTAssertTrue(app.navigationBars["Haushalt"].waitForExistence(timeout: 3))
    }

    // MARK: - Hilfen

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["--disable-healthkit", "--uitest-in-memory", "--demo-household-points"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Heute"].waitForExistence(timeout: 5))
        return app
    }

    /// Scrollt, bis das Element über der Tab-Leiste steht, und tippt es an.
    @MainActor
    private func tapAfterScrolling(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 4) || scroll(to: element, in: app), app.debugDescription)
        _ = scroll(to: element, in: app)
        element.tap()
    }

    @MainActor
    private func scroll(to element: XCUIElement, in app: XCUIApplication) -> Bool {
        func isFree() -> Bool {
            guard element.exists, element.isHittable else { return false }
            let bar = app.tabBars.firstMatch
            return !bar.isHittable || element.frame.maxY < bar.frame.minY
        }
        for _ in 0 ..< 5 where !isFree() { app.swipeUp(velocity: .slow) }
        for _ in 0 ..< 8 where !isFree() { app.swipeDown(velocity: .slow) }
        return isFree()
    }

    /// Schließt einen Dialog über seinen Abbrechen- oder Fertig-Knopf, sonst per Wischen.
    @MainActor
    private func closeSheet(_ app: XCUIApplication, bar: XCUIElement) {
        for label in ["Abbrechen", "Schließen", "Fertig"] where bar.buttons[label].exists {
            bar.buttons[label].tap()
            if bar.waitForNonExistence(timeout: 3) { return }
        }
        app.swipeDown(velocity: .fast)
        XCTAssertTrue(bar.waitForNonExistence(timeout: 4), "Dialog geht nicht zu")
    }

    @MainActor
    private func openList(named name: String, in app: XCUIApplication) {
        // Der Pfeil zum Einklappen heißt für VoiceOver wie die Liste.
        let link = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@ AND identifier != 'todoList.collapse'", name)
        ).firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 3), "Liste \(name) fehlt")
        link.tap()
        XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 3), "Liste \(name) nicht offen")
    }
}
