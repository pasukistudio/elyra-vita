@testable import Elyra_Vita
import XCTest

/// Zielwahl: welcher Tab sich öffnet und was dabei offen bleibt.
@MainActor
final class AppNavigationTests: XCTestCase {
    private func deep() -> AppNavigation {
        AppNavigation(
            section: .overview,
            overview: [.history, .trend(.water, range: .month, fromHistory: true)],
            tasks: [TodoList(name: "Haushalt")],
            shopping: [ShoppingList(name: "Wocheneinkauf")]
        )
    }

    func testBeginntAufHeuteOhneUnterseiten() {
        let navigation = AppNavigation()
        XCTAssertEqual(navigation.section, .overview)
        XCTAssertTrue(navigation.overview.isEmpty && navigation.tasks.isEmpty && navigation.shopping.isEmpty)
    }

    /// Eine offene Unterseite würde das Ziel verdecken.
    func testZielOeffnetVonAnfangAn() {
        var navigation = deep()
        navigation.open(.shopping)
        XCTAssertEqual(navigation.section, .shopping)
        XCTAssertTrue(navigation.shopping.isEmpty)

        navigation = deep()
        navigation.open(.tasks)
        XCTAssertEqual(navigation.section, .tasks)
        XCTAssertTrue(navigation.tasks.isEmpty)

        navigation = deep()
        navigation.open(.overview)
        XCTAssertTrue(navigation.overview.isEmpty)
    }

    func testAndereTabsBleibenWieSieSind() {
        var navigation = deep()
        let before = navigation
        navigation.open(.habits)
        XCTAssertEqual(navigation.section, .habits)
        XCTAssertEqual(navigation.overview, before.overview)
        XCTAssertEqual(navigation.tasks, before.tasks)
        XCTAssertEqual(navigation.shopping, before.shopping)
    }

    func testSeitenAufHeuteLiegenUebereinander() {
        var navigation = AppNavigation()
        navigation.show(.history)
        navigation.show(.trend(.weight, range: .threeMonths, fromHistory: true))
        XCTAssertEqual(navigation.overview, [.history, .trend(.weight, range: .threeMonths, fromHistory: true)])
    }

    /// Von der Mitteilung bis zum Tab, auch beim Kaltstart (Wunsch liegt schon bereit).
    func testMitteilungFuehrtZumTab() throws {
        let cases: [(String, [AnyHashable: Any], AppSection)] = [
            ("shopping-1", ["vita": ["kind": "list_news", "area": "shopping"]], .shopping),
            ("abc", ["vita": ["kind": "chores"]], .tasks),
            ("chore-x-2026-12-16", [:], .tasks),
            ("habit-x", [HabitNotificationAction.habitIDKey: "x"], .habits),
        ]
        for (identifier, userInfo, expected) in cases {
            let section = try XCTUnwrap(HabitNotificationResponder.section(identifier: identifier, userInfo: userInfo))
            NotificationRoute.request(section, notifying: NotificationCenter())
            var navigation = deep()
            navigation.open(try XCTUnwrap(NotificationRoute.take()))
            XCTAssertEqual(navigation.section, expected, identifier)
        }
    }
}
