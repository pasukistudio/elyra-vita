import SwiftData
import SwiftUI
import XCTest
@testable import Elyra_Vita

/// Farbstimmung und Zeichen ohne Foto, Idee für heute Abend.
@MainActor
final class RecipeAppearanceTests: XCTestCase {
    func testDishIsRecognizedByItsName() {
        func look(_ title: String) -> RecipeAppearance { RecipeAppearance(title: title) }
        XCTAssertEqual(look("Möhrensuppe").symbol, .system("carrot.fill"))
        XCTAssertEqual(look("Möhrenkuchen").symbol, .system("birthday.cake.fill"))
        XCTAssertEqual(look("Hühnersuppe mit Reis").symbol, .bowl(steam: true))
        XCTAssertEqual(look("Lachs mit Kartoffelpüree").mood, .salmon)
        XCTAssertEqual(look("Tortellini").symbol, .system("fork.knife"))
        XCTAssertEqual(look("Pfannkuchen").symbol, .system("frying.pan.fill"))
        XCTAssertEqual(RecipeAppearance.bookSymbol(for: "Schnell gemacht"), .system("timer"))
        XCTAssertEqual(RecipeAppearance.bookSymbol(for: "Alltag"), .system("book.closed.fill"))
    }

    func testUnknownDishKeepsItsMood() {
        let id = UUID()
        XCTAssertEqual(RecipeAppearance(title: "Omas Bestes", id: id), RecipeAppearance(title: "Omas Bestes", id: id))
        let moods = Set((0 ..< 200).map { _ in RecipeAppearance(title: "Omas Bestes", id: UUID()).mood })
        XCTAssertEqual(moods.count, RecipeMood.allCases.count)
    }

    /// Schrift 4,5:1 auf dem Grund, Weiß auch im Kochmodus.
    func testTextIsReadableOnEveryMood() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            let ink = UIColor(RecipeMood.ink).resolvedColor(with: traits)
            for mood in RecipeMood.allCases {
                XCTAssertGreaterThanOrEqual(
                    VitaContrast.ratio(ink, UIColor(mood.ground).resolvedColor(with: traits)), 4.5, "\(mood)"
                )
                XCTAssertGreaterThanOrEqual(
                    VitaContrast.ratio(.white, UIColor(mood.deepGround).resolvedColor(with: traits)), 7, "\(mood)"
                )
            }
        }
    }

    // MARK: Idee

    func testIdeasSuitTheEveningAndHaveIngredients() {
        let recipes = ["Möhrensuppe", "Haferbrei", "Apfelkuchen", "Rührei", "Leer"].map { Recipe(title: $0) }
        let breakfast = Recipe(title: "Aufstrich", category: "Frühstück")
        let filled = Set((recipes.dropLast() + [breakfast]).map(\.id))
        let ideas = RecipeIdea.candidates(from: recipes + [breakfast], withIngredients: filled)
        XCTAssertEqual(Set(ideas.map(\.title)), ["Möhrensuppe", "Rührei"])
    }

    func testIdeaChangesDailyAndOnRequest() throws {
        let today = Date.now
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: today))
        let first = try XCTUnwrap(RecipeIdea.index(count: 3, on: today, skipped: 0))
        XCTAssertEqual(RecipeIdea.index(count: 3, on: today, skipped: 1), (first + 1) % 3)
        XCTAssertEqual(RecipeIdea.index(count: 3, on: tomorrow, skipped: 0), (first + 1) % 3)
        XCTAssertNil(RecipeIdea.index(count: 1, on: today, skipped: 0))
    }

    // MARK: Demodaten

    func testDemoRecipesFillEveryPage() throws {
        let context = ModelContext(try TestStore.inMemory())
        RecipeDemo.seed(in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Recipe>()), 8)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<RecipeBook>()), 2)
        XCTAssertGreaterThan(try context.fetchCount(FetchDescriptor<RecipeBookMembership>()), 0)
    }
}
