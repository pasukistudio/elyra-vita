import Foundation
import SwiftData
import XCTest
@testable import Elyra_Vita

/// Zutaten auf die Einkaufsliste setzen und genau diese wieder zurücknehmen.
@MainActor
final class RecipeShoppingTests: XCTestCase {
    private var context: ModelContext!
    private var list: ShoppingList!
    private let recipe = Recipe(title: "Suppe", servings: 2)

    override func setUp() async throws {
        context = ModelContext(try TestStore.inMemory())
        list = ShoppingList(name: "Wocheneinkauf")
        context.insert(list)
        try context.save()
    }

    private func ingredient(_ name: String, _ amount: String, _ unit: String) -> RecipeIngredient {
        RecipeIngredient(recipeID: recipe.id, name: name, amount: amount, unit: unit)
    }

    private func add(_ ingredients: [RecipeIngredient], servings: Int = 2) throws -> RecipeShopping.Addition {
        try XCTUnwrap(RecipeShopping.add(ingredients, baseServings: 2, servings: servings, to: list, in: context))
    }

    /// „Mehl 200.0 g“ je offenem oder erledigtem Artikel.
    private func items() throws -> [String] {
        try context.fetch(FetchDescriptor<ShoppingListItem>(sortBy: [SortDescriptor(\.sortOrder)]))
            .map { "\($0.name) \($0.quantity) \($0.unit)" }
    }

    // MARK: Hinzufügen

    func testCheckedIngredientsStayOffTheList() throws {
        let (flour, milk, blank) = (ingredient("Mehl", "200", "g"), ingredient("Milch", "1", "l"), ingredient(" ", "1", ""))
        let missing = RecipeShopping.missing([flour, milk, blank], checked: [flour.id])
        XCTAssertEqual(missing.map(\.name), ["Milch"])
        _ = try add(missing)
        XCTAssertEqual(try items(), ["Milch 1.0 l"])
        XCTAssertTrue(RecipeShopping.missing([flour, milk], checked: [flour.id], added: [milk.id]).isEmpty)
    }

    func testAmountsFollowTheChosenServings() throws {
        _ = try add([ingredient("Mehl", "200", "g"), ingredient("Eier", "3", "")], servings: 4)
        XCTAssertEqual(try items(), ["Mehl 400.0 g", "Eier 6.0 Stück"])
    }

    func testNothingToAddCreatesNoList() throws {
        XCTAssertNil(RecipeShopping.add([], baseServings: 2, servings: 2, to: nil, in: context))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ShoppingList>()), 1)
    }

    // MARK: Rückgängig

    func testUndoRemovesOnlyWhatWasAdded() throws {
        ShoppingListEditing.add(name: "Brot", quantity: 1, unit: "Stück", to: list.id, in: context)
        ShoppingListEditing.add(name: "Mehl", quantity: 800, unit: "g", to: list.id, in: context)
        let addition = try add([ingredient("Mehl", "400", "g"), ingredient("Milch", "1", "l")])
        XCTAssertEqual(try items(), ["Brot 1.0 Stück", "Mehl 1200.0 g", "Milch 1.0 l"])

        RecipeShopping.undo(addition, in: context)
        XCTAssertEqual(try items(), ["Brot 1.0 Stück", "Mehl 800.0 g"])
    }

    func testUndoKeepsWhatWasAddedLater() throws {
        let addition = try add([ingredient("Mehl", "400", "g"), ingredient("Milch", "1", "l")])
        ShoppingListEditing.add(name: "Mehl", quantity: 1, unit: "kg", to: list.id, in: context)
        ShoppingListEditing.add(name: "Butter", quantity: 1, unit: "Stück", to: list.id, in: context)

        RecipeShopping.undo(addition, in: context)
        XCTAssertEqual(try items(), ["Mehl 1.0 kg", "Butter 1.0 Stück"])
    }

    func testUndoKeepsItemsThatWereEditedOrBought() throws {
        let addition = try add([ingredient("Mehl", "400", "g"), ingredient("Milch", "1", "l"), ingredient("Eier", "6", "")])
        for item in try context.fetch(FetchDescriptor<ShoppingListItem>()) {
            if item.name == "Mehl" { item.update(note: "Dinkel") }
            if item.name == "Milch" { item.update(isCompleted: true) }
        }
        RecipeShopping.undo(addition, in: context)
        XCTAssertEqual(try items(), ["Mehl 400.0 g", "Milch 1.0 l"])
    }

    func testUndoSkipsItemsDeletedInTheMeantime() throws {
        let addition = try add([ingredient("Mehl", "400", "g"), ingredient("Milch", "1", "l")])
        let flour = try XCTUnwrap(context.fetch(FetchDescriptor<ShoppingListItem>()).first { $0.name == "Mehl" })
        context.delete(flour)
        try context.save()
        RecipeShopping.undo(addition, in: context)
        XCTAssertTrue(try items().isEmpty)
    }

    /// Dieselbe Zutat zweimal im Rezept („Butter“ für Teig und Belag).
    func testUndoHandlesTheSameIngredientTwice() throws {
        ShoppingListEditing.add(name: "Butter", quantity: 250, unit: "g", to: list.id, in: context)
        let addition = try add([ingredient("Butter", "100", "g"), ingredient("Butter", "50", "g")])
        XCTAssertEqual(try items(), ["Butter 400.0 g"])
        RecipeShopping.undo(addition, in: context)
        XCTAssertEqual(try items(), ["Butter 250.0 g"])
    }

    func testUndoRemovesANewListOnlyWhileItIsEmpty() throws {
        func lists() throws -> [String] { try context.fetch(FetchDescriptor<ShoppingList>()).map(\.name).sorted() }
        let milk = ingredient("Milch", "1", "l")
        let first = try XCTUnwrap(RecipeShopping.add([milk], baseServings: 2, servings: 2, to: nil, in: context))
        XCTAssertEqual(try lists(), ["Einkaufsliste", "Wocheneinkauf"])
        RecipeShopping.undo(first, in: context)
        XCTAssertEqual(try lists(), ["Wocheneinkauf"])

        let second = try XCTUnwrap(RecipeShopping.add([milk], baseServings: 2, servings: 2, to: nil, in: context))
        ShoppingListEditing.add(name: "Brot", quantity: 1, unit: "Stück", to: second.listID, in: context)
        RecipeShopping.undo(second, in: context)
        XCTAssertEqual(try lists(), ["Einkaufsliste", "Wocheneinkauf"])
        XCTAssertEqual(try items(), ["Brot 1.0 Stück"])
    }
}
