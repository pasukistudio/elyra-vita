import Foundation
import XCTest
@testable import Elyra_Vita

/// Wann die Uhr-App wieder auf der Startseite beginnt (`WatchHomeReturn`): Eingabeseiten
/// sofort beim Verlassen, Listen erst nach Apples Frist.
final class WatchHomeReturnTests: XCTestCase {
    func testInputPageStartsOverInBackground() {
        for route in [WatchRoute.water, .weight, .habits] {
            XCTAssertTrue(WatchHomeReturn.startsOver(path: [route], at: .background), "\(route)")
        }
    }

    /// Einkauf im Laden: Nach der Pause geht es genau auf der Liste weiter.
    func testListStaysInBackground() {
        for route in [WatchRoute.shopping, .todos] {
            XCTAssertFalse(WatchHomeReturn.startsOver(path: [route], at: .background), "\(route)")
        }
    }

    /// Die Startseite selbst steht nach dem Verlassen wieder ganz oben.
    func testHomeStartsOverInBackground() {
        XCTAssertTrue(WatchHomeReturn.startsOver(path: [], at: .background))
    }

    /// Nach Apples Stunde ohne Bedienung: auch Listen zurück zur Startseite.
    func testLongBreakReturnsHomeFromEveryPage() {
        XCTAssertTrue(WatchHomeReturn.startsOver(path: [], at: .longBreak))
        for route in WatchRoute.allCases {
            XCTAssertTrue(WatchHomeReturn.startsOver(path: [route], at: .longBreak), "\(route)")
        }
    }

    /// Es zählt die erste Seite nach der Startseite: Unterseiten einer Liste folgen der Liste.
    func testFirstPageDecides() {
        XCTAssertFalse(WatchHomeReturn.startsOver(path: [.shopping, .water], at: .background))
        XCTAssertTrue(WatchHomeReturn.startsOver(path: [.water, .shopping], at: .background))
    }

    /// Eingabeseiten: Wasser, Gewohnheiten, Gewicht. Listen: Einkauf, Aufgaben.
    func testEveryRouteHasRule() {
        XCTAssertEqual(WatchRoute.allCases.filter(\.returnsToStartQuickly), [.water, .habits, .weight])
    }
}
