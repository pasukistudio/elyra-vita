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

    // MARK: Essen

    private func entries(in context: ModelContext) throws -> [NutritionEntry] {
        try context.fetch(FetchDescriptor<NutritionEntry>())
    }

    /// „Kochen abschließen“ und „Gegessen“ buchen auf den gewählten Tag, und
    /// „Rückgängig“ nimmt den Eintrag zurück.
    func testEatenPortionsAreBookedOnTheGivenDayAndCanBeUndone() throws {
        let context = ModelContext(try TestStore.inMemory())
        let recipe = Recipe(title: "Curry", servings: 4)
        recipe.caloriesPerServing = 500
        context.insert(recipe)
        let yesterday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: .now))

        XCTAssertTrue(RecipeStore.logEaten(recipe, portions: 1.5, day: yesterday, in: context))

        let entry = try XCTUnwrap(entries(in: context).first)
        XCTAssertTrue(Calendar.current.isDate(entry.date, inSameDayAs: yesterday))
        XCTAssertEqual(entry.source, "recipe")
        XCTAssertEqual(entry.unit, "portion")
        XCTAssertEqual(entry.amount, 1.5)
        XCTAssertEqual(entry.calories, 750, accuracy: 0.001)

        VitaUndoToast.shared.performUndo(try XCTUnwrap(VitaUndoToast.shared.item?.id))
        XCTAssertTrue(try entries(in: context).isEmpty)
    }

    /// 0 Portionen heißt nichts gegessen: kein Eintrag, auch keine 0,1.
    func testZeroPortionsBookNothing() throws {
        let context = ModelContext(try TestStore.inMemory())
        let recipe = Recipe(title: "Curry")
        context.insert(recipe)
        XCTAssertTrue(RecipeStore.logEaten(recipe, portions: 0, day: .now, in: context))
        XCTAssertTrue(try entries(in: context).isEmpty)

        XCTAssertEqual(CookingCompletionSheet.portions(from: "0"), 0)
        XCTAssertEqual(CookingCompletionSheet.portions(from: "0,25"), 0.25)
        XCTAssertNil(CookingCompletionSheet.portions(from: ""))
        XCTAssertNil(CookingCompletionSheet.portions(from: "-1"))
        XCTAssertNil(CookingCompletionSheet.portions(from: "viel"))
    }

    // MARK: Rezeptbücher

    func testBookMembershipIsSetOnceAndDeletingABookKeepsItsRecipes() throws {
        let context = ModelContext(try TestStore.inMemory())
        let recipe = Recipe(title: "Curry")
        let (first, second) = (RecipeBook(name: "Alltag"), RecipeBook(name: "Gäste"))
        context.insert(recipe)
        [first, second].forEach(context.insert)
        func books() throws -> [UUID] { try context.fetch(FetchDescriptor<RecipeBookMembership>()).map(\.bookID) }

        for book in [first, first, second] {
            RecipeStore.setMembership(true, of: recipe.id, in: book.id, context: context)
        }
        XCTAssertEqual(try books().count, 2)
        RecipeStore.setMembership(false, of: recipe.id, in: first.id, context: context)
        XCTAssertEqual(try books(), [second.id])

        RecipeStore.delete(second, in: context)
        XCTAssertTrue(try books().isEmpty)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<RecipeBook>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Recipe>()), 1)
    }
}
