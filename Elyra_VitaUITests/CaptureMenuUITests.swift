import XCTest

/// Das Blatt „Erfassen“ hinter dem Plus-Knopf in der Leiste muss von jedem
/// Tab aus wirken, auch mehrmals hintereinander und wenn in Planen gerade
/// eine Liste offen ist.
final class CaptureMenuUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Startpunkte: die Tabs, jeder Bereich in Planen und je eine offene Liste.
    private static let starts = [
        "Heute", "Essen", "Gewohnheiten", "Aufgaben", "Einkauf", "Analyse", "Aufgabenliste", "Einkaufsliste",
    ]

    // MARK: - Tests

    /// „Gewohnheit“ öffnet ein eigenes Blatt. Ohne Gewohnheit führt es zum
    /// Anlegen; der Weg landet von jedem Startpunkt in Planen › Gewohnheiten,
    /// auch wenn dort gerade eine Liste offen war.
    @MainActor
    func testHabitsTileOpensHabitsFromEveryStart() {
        let app = launch()
        for start in Self.starts {
            for round in 1 ... 2 {
                go(to: start, in: app)
                openCapture(app, from: start)
                app.buttons["capture.habits"].tap()
                let create = app.buttons["habitCheck.create"]
                XCTAssertTrue(create.waitForExistence(timeout: 4), "Gewohnheiten-Blatt nicht offen (Start: \(start))")
                create.tap()
                let editor = app.navigationBars["Neue Gewohnheit"]
                XCTAssertTrue(editor.waitForExistence(timeout: 4), "Editor nicht offen (Start: \(start))")
                closeSheet(app, bar: editor)
                assertHabitsVisible(app, from: "\(start) #\(round)")
            }
        }
    }

    /// Die übrigen Einträge öffnen ihren Dialog von jedem Startpunkt aus.
    @MainActor
    func testEveryCaptureEntryWorksFromEveryStart() {
        let app = launch()
        var water = 0
        for start in Self.starts {
            for (entry, title) in [("capture.meal", "Mahlzeit"), ("capture.water", "Wasser"), ("capture.weight", "Gewicht")] {
                go(to: start, in: app)
                openCapture(app, from: start)
                app.buttons[entry].tap()
                let bar = app.navigationBars[title]
                XCTAssertTrue(bar.waitForExistence(timeout: 4), "\(title) nicht offen (Start: \(start))")
                closeSheet(app, bar: bar)
            }

            go(to: start, in: app)
            openCapture(app, from: start)
            app.buttons["capture.scan"].tap()
            XCTAssertTrue(app.buttons["scanner.close"].waitForExistence(timeout: 5), "Scanner nicht offen (Start: \(start))")
            app.buttons["scanner.close"].tap()
            XCTAssertTrue(app.buttons["scanner.close"].waitForNonExistence(timeout: 4))
            // Ohne Treffer bleibt der Dialog „Mahlzeit“ darunter offen.
            let meal = app.navigationBars["Mahlzeit"]
            XCTAssertTrue(meal.waitForExistence(timeout: 3), "Mahlzeit nach dem Scanner fehlt (Start: \(start))")
            closeSheet(app, bar: meal)

            go(to: start, in: app)
            openCapture(app, from: start)
            app.buttons["capture.quickWater.250"].tap()
            water += 250
            XCTAssertTrue(app.buttons["capture.water"].waitForNonExistence(timeout: 4), "Blatt bleibt offen (Start: \(start))")
            openCapture(app, from: start)
            let detail = app.buttons["capture.water"].label
            XCTAssertTrue(detail.contains("\(water.formatted(.number.locale(Locale(identifier: "de_DE")))) von"),
                          "Wasser nicht gebucht (Start: \(start)): \(detail)")
            app.buttons["Schließen"].tap()
            XCTAssertTrue(app.buttons["capture.water"].waitForNonExistence(timeout: 4))
        }
    }

    // MARK: - Hilfen

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["--disable-healthkit", "--uitest-in-memory", "--demo-household-points"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Erfassen"].waitForExistence(timeout: 5))
        createShoppingList(in: app)
        return app
    }

    /// Die Demo bringt keine Einkaufsliste mit.
    @MainActor
    private func createShoppingList(in app: XCUIApplication) {
        go(to: "Einkauf", in: app)
        let add = app.buttons["toolbar.planning.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 3))
        add.tap()
        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText("Wocheneinkauf")
        app.buttons["Speichern"].tap()
        XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Wocheneinkauf'")).firstMatch
            .waitForExistence(timeout: 3))
    }

    @MainActor
    private func openCapture(_ app: XCUIApplication, from start: String) {
        app.tabBars.buttons["Erfassen"].tap()
        XCTAssertTrue(app.buttons["capture.habits"].waitForExistence(timeout: 3),
                      "Erfassen nicht offen (Start: \(start))\n\(app.debugDescription)")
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

    /// Prüft, dass Planen > Gewohnheiten zu sehen ist (nicht nur gewählt).
    @MainActor
    private func assertHabitsVisible(_ app: XCUIApplication, from start: String,
                                     file: StaticString = #filePath, line: UInt = #line) {
        let picker = app.segmentedControls["planning.areaPicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 4), "Planen-Übersicht nicht zu sehen (Start: \(start))",
                      file: file, line: line)
        let habits = picker.buttons["Gewohnheiten"]
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: habits)
        XCTAssertEqual(XCTWaiter().wait(for: [selected], timeout: 3), .completed,
                       "Gewohnheiten nicht gewählt (Start: \(start))", file: file, line: line)
        XCTAssertTrue(app.tabBars.buttons["Planen"].isSelected, "Tab Planen nicht gewählt (Start: \(start))",
                      file: file, line: line)
        XCTAssertTrue(app.staticTexts["Noch keine Gewohnheit"].exists, "Gewohnheiten nicht zu sehen (Start: \(start))",
                      file: file, line: line)
    }

    /// Wählt einen Startpunkt: Tab, Bereich in Planen oder eine geöffnete Liste.
    @MainActor
    private func go(to start: String, in app: XCUIApplication) {
        switch start {
        case "Gewohnheiten", "Aufgaben", "Einkauf":
            app.tabBars.buttons["Planen"].tap()
            // Eine offene Liste vom vorigen Durchgang erst schließen.
            let back = app.navigationBars.buttons["BackButton"]
            if back.exists { back.tap() }
            let segment = app.segmentedControls["planning.areaPicker"].buttons[start]
            XCTAssertTrue(segment.waitForExistence(timeout: 3), "Planen-Übersicht fehlt vor \(start)")
            segment.tap()
        case "Aufgabenliste":
            go(to: "Aufgaben", in: app)
            openList(named: "Haushalt", in: app)
        case "Einkaufsliste":
            go(to: "Einkauf", in: app)
            openList(named: "Wocheneinkauf", in: app)
        default:
            app.tabBars.buttons[start].tap()
        }
    }

    @MainActor
    private func openList(named name: String, in app: XCUIApplication) {
        let link = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 3), "Liste \(name) fehlt")
        link.tap()
        XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 3), "Liste \(name) nicht offen")
    }
}
