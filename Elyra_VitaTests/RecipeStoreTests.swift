import Foundation
import SwiftData
import XCTest
@testable import Elyra_Vita

/// Rezept löschen und Kochen abschließen: was in der Datenbank landet.
@MainActor
final class RecipeStoreTests: XCTestCase {
    /// Zutaten, Schritte und Zuordnungen hängen nur über die ID am Rezept und
    /// müssen mit ihm gehen; die eines anderen Rezepts bleiben.
    func testDeleteRemovesRecipeWithAllItsRowsAndNothingElse() throws {
        let context = ModelContext(try TestStore.inMemory())
        let soup = Recipe(title: "Linsensuppe")
        let salad = Recipe(title: "Salat")
        let book = RecipeBook(name: "Alltag")
        [soup, salad].forEach(context.insert)
        context.insert(book)
        for recipe in [soup, salad] {
            context.insert(RecipeIngredient(recipeID: recipe.id, name: "Zutat", amount: "1.000", unit: "g"))
            context.insert(RecipeStep(recipeID: recipe.id, instruction: "Kochen"))
            context.insert(RecipeBookMembership(recipeID: recipe.id, bookID: book.id))
        }
        try context.save()

        XCTAssertTrue(RecipeStore.delete(soup, in: context))

        XCTAssertEqual(try context.fetch(FetchDescriptor<Recipe>()).map(\.title), ["Salat"])
        XCTAssertEqual(Set(try context.fetch(FetchDescriptor<RecipeIngredient>()).map(\.recipeID)), [salad.id])
        XCTAssertEqual(Set(try context.fetch(FetchDescriptor<RecipeStep>()).map(\.recipeID)), [salad.id])
        XCTAssertEqual(Set(try context.fetch(FetchDescriptor<RecipeBookMembership>()).map(\.recipeID)), [salad.id])
    }

    /// „Kochen abschließen“ bucht auf den gewählten Tag wie „Gegessen“.
    func testCookingCompletionUsesTheGivenDay() throws {
        let recipe = Recipe(title: "Curry")
        recipe.caloriesPerServing = 500
        let yesterday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: .now))
        let entries = CookingModeView.completionEntries(recipe: recipe, portions: 2, scannedProducts: [], date: yesterday)
        XCTAssertEqual(entries.first?.date, yesterday)
        XCTAssertEqual(entries.first?.calories, 1000)
    }
}
