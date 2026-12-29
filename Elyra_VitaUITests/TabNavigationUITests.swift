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
            for (button, title) in [("overview.addMeal.lunch", "Mahlzeit"), ("Andere Wassermenge", "Wasser"), ("Gewicht eintragen", "Gewicht")] {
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
        let empty = NSPredicate(format: "value BEGINSWITH '0 von '")
        expectation(for: empty, evaluatedWith: app.buttons["overview.water"])
        waitForExpectations(timeout: 3)
    }

    /// Die Karten für Gewohnheiten und Aufgaben führen in ihren Tab.
    @MainActor
    func testTodayLeadsToHabitsAndTasks() {
        let app = launch(["--demo-today"])
        let tile = app.buttons["Dehnen"]
        tapAfterScrolling(tile, in: app)
        XCTAssertTrue((tile.value as? String)?.hasPrefix("Erledigt") == true, app.debugDescription)
        for (card, tab) in [("overview.habits", "Gewohnheiten"), ("overview.tasks", "Aufgaben")] {
            tapAfterScrolling(app.buttons[card], in: app)
            XCTAssertTrue(app.tabBars.buttons[tab].isSelected, "\(card) öffnet \(tab) nicht")
            app.tabBars.buttons["Heute"].tap()
        }
    }

    /// Fällige Aufgaben lassen sich auf Heute abhaken und zurücknehmen; die
    /// Zeile bleibt stehen, erst beim nächsten Öffnen rückt etwas nach.
    @MainActor
    func testTasksCheckOffOnToday() {
        let app = launch(["--demo-today"])
        let parcel = row("Paket abholen", in: app), towels = row("Handtücher wechseln", in: app)
        XCTAssertTrue(scroll(to: parcel, in: app), app.debugDescription)
        XCTAssertGreaterThanOrEqual(parcel.frame.height, 44)
        let place = parcel.frame, next = towels.frame
        for state in ["erledigt", "offen", "erledigt"] {
            parcel.tap()
            expectation(for: NSPredicate(format: "value == %@", state), evaluatedWith: parcel)
            waitForExpectations(timeout: 3)
            XCTAssertEqual(parcel.frame.minY, place.minY, accuracy: 1)
            XCTAssertEqual(towels.frame.minY, next.minY, accuracy: 1)
        }
        XCTAssertTrue(app.tabBars.buttons["Heute"].isSelected, "Abhaken darf die Seite nicht wechseln")

        tapAfterScrolling(app.buttons["overview.tasks.more"], in: app)
        XCTAssertTrue(app.tabBars.buttons["Aufgaben"].isSelected)
        app.tabBars.buttons["Heute"].tap()
        XCTAssertTrue(app.buttons["overview.tasks"].waitForExistence(timeout: 3))
        XCTAssertTrue(parcel.waitForNonExistence(timeout: 3), app.debugDescription)
    }

    /// Wischen über eine Aufgabe wechselt den Tag und hakt sie nicht ab.
    @MainActor
    func testDaySwipeDoesNotCheckOffTask() {
        let app = launch(["--demo-today"])
        let parcel = row("Paket abholen", in: app)
        XCTAssertTrue(scroll(to: parcel, in: app), app.debugDescription)
        parcel.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
            .press(forDuration: 0.02, thenDragTo: parcel.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)))
        XCTAssertTrue(app.buttons["overview.today"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertFalse(app.buttons["undoToast.undo"].exists)
        XCTAssertEqual(parcel.value as? String, "offen")
    }

    /// Wischen, das auf demselben Knopf endet, trägt kein Wasser ein, hakt keine
    /// Gewohnheit ab und öffnet nichts, auch wenn der Finger am Ende kurz liegen bleibt.
    @MainActor
    func testDaySwipeDoesNotPressButtons() {
        let app = launch(["--demo-today"])
        let today = app.buttons["overview.today"]
        let names = ["250 Milliliter", "Dehnen", "Wasser"]
        for (name, hold) in names.flatMap({ [($0, 0.0), ($0, 0.6)] }) {
            let button = name == "Wasser" ? app.buttons["overview.water"] : row(name, in: app)
            XCTAssertTrue(scroll(to: button, in: app), app.debugDescription)
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)).press(
                forDuration: 0.02, thenDragTo: button.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)),
                withVelocity: .default, thenHoldForDuration: hold
            )
            XCTAssertTrue(today.waitForExistence(timeout: 3), "Kein Tageswechsel über \(name), \(hold) s")
            XCTAssertFalse(app.buttons["undoToast.undo"].waitForExistence(timeout: 1), "\(name) ausgelöst, \(hold) s")
            today.tap()
            XCTAssertTrue(today.waitForNonExistence(timeout: 3))
        }
    }

    /// Auf Heute führt Wischen nach links nirgendwohin: Abgehaktes bleibt stehen.
    @MainActor
    func testSwipeForwardOnTodayKeepsCheckedTask() {
        let app = launch(["--demo-today"], withPoints: false)
        let parcel = row("Paket abholen", in: app)
        tapAfterScrolling(parcel, in: app)
        XCTAssertTrue(app.buttons["undoToast.undo"].waitForExistence(timeout: 3))
        let header = app.buttons["overview.tasks"]
        header.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
            .press(forDuration: 0.02, thenDragTo: header.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)))
        XCTAssertFalse(parcel.waitForNonExistence(timeout: 2), "Erledigte Aufgabe verschwunden")
        XCTAssertTrue((parcel.value as? String)?.hasPrefix("erledigt") == true, app.debugDescription)
        XCTAssertTrue(app.tabBars.buttons["Heute"].isSelected)
    }

    /// Gewohnheit und Aufgabe auf Heute abhaken und im Hinweis zurücknehmen.
    @MainActor
    func testTodayChecksOffWithUndo() {
        let app = launch(["--demo-today"], withPoints: false)
        let undo = app.buttons["undoToast.undo"].firstMatch
        for (name, open, done) in [("Dehnen", "Offen", "Erledigt"), ("Paket abholen", "offen", "erledigt")] {
            let entry = row(name, in: app)
            tapAfterScrolling(entry, in: app)
            XCTAssertTrue(undo.waitForExistence(timeout: 3), "Rückgängig fehlt nach \(name)")
            XCTAssertTrue((entry.value as? String)?.hasPrefix(done) == true, app.debugDescription)
            undo.tap()
            XCTAssertTrue(undo.waitForNonExistence(timeout: 3))
            XCTAssertTrue((entry.value as? String)?.hasPrefix(open) == true, app.debugDescription)
        }
    }

    /// Ein früherer Tag und der Weg zurück, dazu der Verlauf eines Nährwerts.
    @MainActor
    func testDayStripAndNutrientTrend() {
        let app = launch(["--demo-today"])
        let days = app.descendants(matching: .any)["dayStrip"].firstMatch.buttons
        XCTAssertEqual(days.count, 7)
        XCTAssertTrue(days.element(boundBy: 6).label.hasPrefix("Heute"))
        days.element(boundBy: 5).tap()
        let back = app.buttons["overview.today"]
        XCTAssertTrue(back.waitForExistence(timeout: 3), app.debugDescription)
        back.tap()
        XCTAssertTrue(back.waitForNonExistence(timeout: 3))

        app.buttons["overview.meals"].tap()
        let protein = app.buttons["nutrition.macro.protein"]
        XCTAssertTrue(protein.waitForExistence(timeout: 3), app.debugDescription)
        protein.tap()
        XCTAssertTrue(app.navigationBars["Eiweiß"].waitForExistence(timeout: 3), app.debugDescription)
    }

    /// Ohne Kalorien fragt das Speichern nach, statt still 0 kcal zu nehmen.
    @MainActor
    func testCustomFoodAsksForMissingCalories() {
        let app = launch()
        app.buttons["overview.meals"].tap()
        app.buttons["nutrition.customFoods"].tap()
        app.buttons["Eigenes Lebensmittel anlegen"].tap()
        let name = app.textFields["Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText("Testkeks")
        app.buttons["Speichern"].tap()
        let alert = app.alerts["Kalorien fehlen"]
        XCTAssertTrue(alert.waitForExistence(timeout: 3), app.debugDescription)
        alert.buttons["Kalorien eintragen"].tap()
        XCTAssertTrue(name.exists, "Das Blatt muss offen bleiben")
        // Eine echte 0 geht ohne Rückfrage durch.
        let calories = app.textFields["Kalorien"]
        calories.tap()
        calories.typeText("0")
        app.buttons["Speichern"].tap()
        XCTAssertTrue(app.staticTexts["Testkeks"].waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertFalse(alert.exists)
    }

    // MARK: - Anlegen in den Tabs

    @MainActor
    func testNewHabitOpensFromItsTab() {
        let app = launch()
        app.tabBars.buttons["Gewohnheiten"].tap()
        XCTAssertTrue(app.staticTexts["Noch keine Gewohnheit"].waitForExistence(timeout: 3))
        app.buttons["Gewohnheit anlegen"].tap()
        let editor = app.navigationBars["Gewohnheit"]
        XCTAssertTrue(editor.waitForExistence(timeout: 4), "Editor nicht offen")
        closeSheet(app, bar: editor)
    }

    /// Abhaken mit einem Tipp auf die Zeile, Rückgängig im Hinweis, Gestern nachholen.
    @MainActor
    func testHabitChecksOffAndCatchesUp() {
        let app = launch(["--demo-habits"])
        app.tabBars.buttons["Gewohnheiten"].tap()
        XCTAssertTrue(app.staticTexts["2 von 5 geschafft"].waitForExistence(timeout: 4), app.debugDescription)
        row("Spazieren gehen", in: app).tap()
        XCTAssertTrue(app.staticTexts["3 von 5 geschafft"].waitForExistence(timeout: 3), app.debugDescription)
        app.buttons["undoToast.undo"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["2 von 5 geschafft"].waitForExistence(timeout: 3))

        XCTAssertTrue(row("Dehnen, Gestern fehlt, davor 5 Tage", in: app).exists, app.debugDescription)
        app.buttons["Dehnen für gestern nachholen"].tap()
        XCTAssertTrue(row("Dehnen, 6 Tage in Folge", in: app).waitForExistence(timeout: 3), app.debugDescription)
        app.buttons["Dehnen, gestern nachgeholt"].tap()
        XCTAssertTrue(app.buttons["Dehnen für gestern nachholen"].waitForExistence(timeout: 3))
    }

    /// Ein erreichtes Wochenziel lässt sich weiter abhaken und zurücknehmen,
    /// statt das Blatt zu öffnen.
    @MainActor
    func testReachedWeeklyGoalCanBeCheckedAgain() {
        let app = launch(["--demo-habits"])
        app.tabBars.buttons["Gewohnheiten"].tap()
        let windows = row("Fenster putzen", in: app)
        for _ in 0 ..< 6 where !(windows.exists && windows.isHittable) { app.swipeUp() }
        for state in ["erledigt", "heute noch nicht abgehakt"] {
            // Montags ist das Ziel ohne den Haken von heute noch offen.
            let isMonday = Calendar.current.component(.weekday, from: .now) == 2
            let expected = isMonday && state != "erledigt" ? "offen" : state
            windows.tap()
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: windows)
            XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 4), .completed, app.debugDescription)
            XCTAssertFalse(app.navigationBars["Ändern"].exists)
        }
    }

    /// Wischen mit Rückfrage, dann „Bearbeiten“ und Löschen im Blatt.
    @MainActor
    func testHabitDeletesFromRowAndEditor() {
        let app = launch(["--demo-habits"])
        app.tabBars.buttons["Gewohnheiten"].tap()
        let walk = row("Spazieren gehen", in: app)
        XCTAssertTrue(walk.waitForExistence(timeout: 4))
        walk.swipeLeft()
        app.buttons["Löschen"].firstMatch.tap()
        XCTAssertTrue(app.alerts.buttons["Löschen"].waitForExistence(timeout: 3))
        app.alerts.buttons["Löschen"].tap()
        XCTAssertTrue(walk.waitForNonExistence(timeout: 4))

        app.buttons["Bearbeiten"].firstMatch.tap()
        // Mit Komma, sonst trifft es den Griff zum Ordnen.
        let stretch = row("Dehnen,", in: app)
        stretch.tap()
        let editor = app.navigationBars["Ändern"]
        XCTAssertTrue(editor.waitForExistence(timeout: 4))
        let delete = app.buttons["Gewohnheit löschen"]
        for _ in 0 ..< 8 where !(delete.exists && delete.isHittable) { app.swipeUp() }
        delete.tap()
        XCTAssertTrue(app.alerts.buttons["Löschen"].waitForExistence(timeout: 3))
        app.alerts.buttons["Löschen"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 4))
        XCTAssertTrue(stretch.waitForNonExistence(timeout: 4), app.debugDescription)
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// Eine Liste je Seite: Die gewählte bleibt beim Tabwechsel stehen, und
    /// Anlegen, Bearbeiten und Löschen gehen auch mit nur einer Liste.
    @MainActor
    func testListsSwitchAndStayInTheirTab() {
        let app = launch(["--demo-todo-lists"])
        app.tabBars.buttons["Einkauf"].tap()
        choose("Drogerie", from: "shopping.lists", in: app)
        XCTAssertTrue(row("Zahnpasta", in: app).waitForExistence(timeout: 3))
        XCTAssertFalse(row("Tomaten", in: app).exists)

        app.tabBars.buttons["Aufgaben"].tap()
        choose("Garten", from: "tasks.lists", in: app)
        XCTAssertTrue(row("Rasen mähen", in: app).waitForExistence(timeout: 3))

        app.tabBars.buttons["Einkauf"].tap()
        XCTAssertTrue(row("Zahnpasta", in: app).waitForExistence(timeout: 3))

        // Gelöscht: Die Seite zeigt die übrige Liste, und es bleibt alles erreichbar.
        app.buttons["shopping.lists"].tap()
        app.buttons["Liste löschen"].tap()
        app.buttons["Löschen"].firstMatch.tap()
        XCTAssertTrue(row("Tomaten", in: app).waitForExistence(timeout: 4))
        app.buttons["shopping.lists"].tap()
        XCTAssertTrue(app.buttons["Neue Liste"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Liste bearbeiten"].exists && app.buttons["Liste löschen"].exists)

        // Eine neue Liste ist gleich gewählt.
        app.buttons["Neue Liste"].tap()
        let name = app.textFields["Name der Einkaufsliste"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText("Grillen")
        app.buttons["Speichern"].tap()
        XCTAssertTrue(app.staticTexts["Die Liste ist leer"].waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertTrue(app.buttons["shopping.lists"].label.hasPrefix("Grillen"))
    }

    /// Abhaken mit einem Tipp auf die Zeile, Rückgängig im Hinweis.
    @MainActor
    func testShoppingItemGoesToTheCartAndBack() {
        let app = launch(["--demo-todo-lists"])
        app.tabBars.buttons["Einkauf"].tap()
        XCTAssertTrue(app.staticTexts["3 von 11 im Wagen"].waitForExistence(timeout: 4), app.debugDescription)
        row("Bananen", in: app).tap()
        XCTAssertTrue(app.staticTexts["4 von 11 im Wagen"].waitForExistence(timeout: 3))
        app.buttons["undoToast.undo"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["3 von 11 im Wagen"].waitForExistence(timeout: 3))

        let field = app.textFields["Artikel hinzufügen"]
        field.tap()
        field.typeText("3 Gurken\n")
        XCTAssertTrue(app.staticTexts["3 von 12 im Wagen"].waitForExistence(timeout: 3))
        XCTAssertTrue(row("Gurken, 3 Stück", in: app).exists)
    }

    /// Wischen, Löschen und die Rückfrage: Die Zeile bleibt bis zur Bestätigung stehen.
    @MainActor
    func testSwipeToDeleteAsksFirst() {
        let app = launch(["--demo-todo-lists"])
        // „Haushalt“ zählt Punkte, „Garten“ ist eine einfache Liste.
        for (tab, switcher, list, title) in [
            ("Aufgaben", "tasks.lists", "Haushalt", "Bad putzen"), ("Aufgaben", "tasks.lists", "Garten", "Rasen mähen"),
            ("Einkauf", "shopping.lists", "Wocheneinkauf", "Bananen"),
        ] {
            app.tabBars.buttons[tab].tap()
            if !app.buttons[switcher].label.hasPrefix(list) { choose(list, from: switcher, in: app) }
            let entry = row(title, in: app)
            XCTAssertTrue(entry.waitForExistence(timeout: 3) || scroll(to: entry, in: app), "\(title) fehlt")
            _ = scroll(to: entry, in: app)
            entry.swipeLeft()
            app.buttons["Löschen"].firstMatch.tap()
            let confirm = app.alerts.buttons["Löschen"]
            XCTAssertTrue(confirm.waitForExistence(timeout: 3), app.debugDescription)
            confirm.tap()
            XCTAssertTrue(entry.waitForNonExistence(timeout: 4), "\(title) nicht gelöscht")
            XCTAssertEqual(app.state, .runningForeground)
        }
    }

    /// Der Knopf einer leeren Seite ist groß genug zum Tippen.
    @MainActor
    func testEmptyPageButtonIsLargeEnough() {
        let app = launch()
        app.tabBars.buttons["Einkauf"].tap()
        let button = app.buttons["Einkaufsliste anlegen"]
        XCTAssertTrue(button.waitForExistence(timeout: 3))
        XCTAssertGreaterThanOrEqual(button.frame.height, 44)
    }

    // MARK: - Hilfen

    @MainActor
    private func launch(_ arguments: [String] = [], withPoints: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["--disable-healthkit", "--uitest-in-memory"] + arguments
        if withPoints { app.launchArguments.append("--demo-household-points") }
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
    private func row(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    @MainActor
    private func choose(_ name: String, from switcher: String, in app: XCUIApplication) {
        let menu = app.buttons[switcher]
        XCTAssertTrue(menu.waitForExistence(timeout: 4), app.debugDescription)
        menu.tap()
        let entry = row(name, in: app)
        XCTAssertTrue(entry.waitForExistence(timeout: 3), "Liste \(name) fehlt")
        entry.tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 3))
    }
}
