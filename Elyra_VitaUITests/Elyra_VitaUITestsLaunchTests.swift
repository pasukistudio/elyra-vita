//
//  Elyra_VitaUITestsLaunchTests.swift
//  Elyra_VitaUITests
//
//  Created by Pascal Smigielski on 14.08.26.
//

import XCTest

// MARK: - Elyra_VitaUITestsLaunchTests

/// Prüft den isolierten App-Start und erzeugt einen dauerhaft sichtbaren Screenshot.
final class Elyra_VitaUITestsLaunchTests: XCTestCase {
    // MARK: - Test-Konfiguration

    override class var runsForEachTargetApplicationUIConfiguration: Bool {
        true
    }

    override func setUpWithError() throws {
        // Der Test soll beim ersten Fehler abbrechen.
        continueAfterFailure = false
    }

    // MARK: - Start-Screenshot

    @MainActor
    func testLaunch() throws {
        let app = XCUIApplication()
        app.launchArguments += ["--disable-healthkit", "--uitest-in-memory"]
        app.launch()

        // Insert steps here to perform after app launch but before taking a screenshot,
        // such as logging into a test account or navigating somewhere in the app
        // XCUIAutomation Documentation
        // https://developer.apple.com/documentation/xcuiautomation

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Launch Screen"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - Navigation

    func testTabBarHasFourTabsAndCapture() {
        let app = launchedApp()

        for title in ["Heute", "Essen", "Planen", "Analyse", "Erfassen"] {
            XCTAssertTrue(app.tabBars.buttons[title].waitForExistence(timeout: 3), "Tab \(title) fehlt")
        }
        XCTAssertFalse(app.tabBars.buttons["Rezepte"].exists)
    }

    func testCaptureTabOpensQuickActions() {
        let app = launchedApp()

        app.tabBars.buttons["Erfassen"].tap()

        XCTAssertTrue(app.buttons["capture.meal"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["capture.water"].exists)
        XCTAssertTrue(app.buttons["capture.weight"].exists)
        XCTAssertTrue(app.buttons["capture.habits"].exists)
        XCTAssertTrue(app.buttons["capture.scan"].exists)
        // Der zuvor gewählte Tab bleibt aktiv.
        XCTAssertTrue(app.tabBars.buttons["Heute"].isSelected)
    }

    func testEveryTabHasProfileButton() {
        let app = launchedApp()

        for title in ["Heute", "Essen", "Planen", "Analyse"] {
            app.tabBars.buttons[title].tap()
            XCTAssertTrue(app.buttons["toolbar.profile"].waitForExistence(timeout: 3), "Profil fehlt auf \(title)")
        }
    }

    func testCaptureShowsWaterQuickChoice() {
        let app = launchedApp()

        app.tabBars.buttons["Erfassen"].tap()

        // Standard-Favoriten oder eigene Mengen: mindestens eine Schnellwahl.
        let quickWater = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'capture.quickWater.'"))
        XCTAssertTrue(quickWater.firstMatch.waitForExistence(timeout: 3), app.debugDescription)
    }

    func testProfileShowsGroupedSettings() {
        let app = launchedApp()

        app.buttons["toolbar.profile"].firstMatch.tap()

        XCTAssertTrue(app.navigationBars["Profil"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(app.textFields["settings.name"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.otherElements["settings.calorieGoal"].exists || app.steppers["settings.calorieGoal"].exists)
        XCTAssertTrue(app.buttons["settings.waterFavorites"].exists)
        XCTAssertTrue(app.buttons["settings.accent.blue"].exists)

        // Erinnerungen und Apple Health stehen weiter unten.
        let health = app.descendants(matching: .any)["settings.health.state"]
        for _ in 0 ..< 4 where !health.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(health.exists, app.debugDescription)
    }

    func testRecipesLiveUnderFood() {
        let app = launchedApp()

        app.tabBars.buttons["Essen"].tap()
        let recipes = app.segmentedControls["nutrition.areaPicker"].buttons["Rezepte"]
        XCTAssertTrue(recipes.waitForExistence(timeout: 3), app.debugDescription)
        recipes.tap()

        XCTAssertTrue(app.buttons["Neues Rezept"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["toolbar.profile"].exists)
    }

    func testRecipesShowSearchAndFilterWithoutPullingDown() throws {
        let app = launchedApp()

        app.tabBars.buttons["Essen"].tap()
        let recipes = app.segmentedControls["nutrition.areaPicker"].buttons["Rezepte"]
        XCTAssertTrue(recipes.waitForExistence(timeout: 3))
        recipes.tap()

        // Ohne Rezepte gibt es nur den Leerzustand; dann ist nichts zu filtern.
        if app.buttons["Rezept anlegen"].waitForExistence(timeout: 2) {
            throw XCTSkip("Keine Rezepte auf diesem Gerät")
        }
        XCTAssertTrue(app.textFields["recipes.search"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(app.buttons["recipes.sort"].exists)
        // Nur ein Plus-Knopf für neue Rezepte.
        XCTAssertEqual(app.buttons.matching(identifier: "recipes.add").count, 1)

        app.buttons["recipes.filter"].tap()
        let show = app.buttons["recipeFilter.show"]
        XCTAssertTrue(show.waitForExistence(timeout: 3), app.debugDescription)
        show.tap()
        XCTAssertTrue(app.textFields["recipes.search"].waitForExistence(timeout: 3))
    }

    func testDiaryHasOneSearchEntryAndPlusPerMeal() {
        let app = launchedApp()

        app.tabBars.buttons["Essen"].tap()
        XCTAssertTrue(app.buttons["nutrition.search"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(app.buttons["nutrition.scan"].exists)
        XCTAssertTrue(app.buttons["nutrition.add.breakfast"].exists)

        app.buttons["nutrition.add.breakfast"].tap()
        XCTAssertTrue(app.textFields["addFood.search"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(app.buttons["Barcode scannen"].exists)
    }

    // MARK: - Test-Helfer

    private func launchedApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["--disable-healthkit", "--uitest-in-memory"]
        app.launch()
        return app
    }
}
