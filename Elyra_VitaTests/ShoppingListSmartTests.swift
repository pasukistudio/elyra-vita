import SwiftData
import UIKit
import XCTest
@testable import Elyra_Vita

@MainActor
final class ShoppingListSmartTests: XCTestCase {
    // MARK: Abteilungen

    func testItemsLandInTheRightDepartment() {
        let expected: [ShoppingCategory: [String]] = [
            .produce: [
                "Tomaten", "Äpfel", "Bananen", "Zwiebeln", "Kartoffeln", "Gurke", "Wassermelone",
                "Frühlingszwiebeln", "Petersilie", "Rote Bete", "Süßkartoffeln",
            ],
            .bakery: ["Brötchen", "Vollkornbrot", "Toast", "Laugenbrezel", "Croissants"],
            .dairy: [
                "Milch", "Vollmilch", "Hafermilch", "Butter", "Joghurt", "Naturjoghurt", "Eier", "Ei",
                "Frischkäse", "Mozzarella", "Sahne", "Tofu",
            ],
            .meat: ["Hähnchenbrust", "Hackfleisch", "Lachs", "Bratwurst", "Schinken", "Rindersteak"],
            .frozen: ["Tiefkühlpizza", "Pommes", "Eiscreme", "Fischstäbchen", "Eiswürfel"],
            .pantry: [
                "Nudeln", "Spaghetti", "Basmatireis", "Weizenmehl", "Olivenöl", "Tomatenmark", "Passata",
                "Haferflocken", "Kokosmilch", "Tomatensauce", "Linsen", "Zucker", "Salz",
            ],
            .drinks: ["Mineralwasser", "Apfelsaft", "Cola", "Bier", "Kaffee", "Tee", "Hafer Drink"],
            .sweets: ["Schokolade", "Gummibärchen", "Chips", "Kekse", "Milchschokolade"],
            .household: ["Spülmittel", "Toilettenpapier", "Zahnpasta", "Alufolie", "Waschmittel", "Duschgel"],
            .other: ["Geschenkpapier", "Xyz"],
        ]
        for (category, names) in expected {
            for name in names {
                XCTAssertEqual(ShoppingCategory.detect(name), category, name)
            }
        }
    }

    // MARK: Abschnitt und Listenansicht

    func testGroupsSortOpenByDepartmentAndKeepCompletedApart() {
        let listID = UUID()
        let milk = ShoppingListItem(listID: listID, name: "Milch", sortOrder: 2)
        let apples = ShoppingListItem(listID: listID, name: "Äpfel", sortOrder: 1)
        let tomatoes = ShoppingListItem(listID: listID, name: "Tomaten", sortOrder: 0)
        let bread = ShoppingListItem(listID: listID, name: "Brötchen", sortOrder: 3)
        bread.update(isCompleted: true)

        let groups = ShoppingListGroups(items: [milk, apples, bread, tomatoes], history: [])

        XCTAssertEqual(groups.open.map(\.category), [.produce, .dairy])
        XCTAssertEqual(groups.open.first?.items.map(\.name), ["Tomaten", "Äpfel"])
        XCTAssertEqual(groups.completed.map(\.name), ["Brötchen"])
    }

    func testToggleMarksListChangedAndCleanupRemovesOnlyOlderDays() throws {
        let context = ModelContext(try TestStore.inMemory())
        let list = ShoppingList(name: "Wocheneinkauf")
        list.updatedAt = .distantPast
        let item = ShoppingListItem(listID: list.id, name: "Milch")
        context.insert(list)
        context.insert(item)

        ShoppingListEditing.toggle(item, in: list, context: context)
        XCTAssertTrue(item.isCompleted)
        XCTAssertGreaterThan(list.updatedAt, .distantPast)

        XCTAssertFalse(ShoppingListEditing.removeCompletedFromPreviousDays([item], in: context))
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now
        XCTAssertTrue(ShoppingListEditing.removeCompletedFromPreviousDays([item], in: context, now: tomorrow))
        XCTAssertTrue(try context.fetch(FetchDescriptor<ShoppingListItem>()).isEmpty)
    }

    func testDepartmentsFollowTheSupermarketRoute() {
        XCTAssertEqual(ShoppingCategory.allCases.first, .produce)
        XCTAssertEqual(ShoppingCategory.allCases.last, .other)
        XCTAssertEqual(Set(ShoppingCategory.allCases.map(\.rawValue)).count, ShoppingCategory.allCases.count)
    }

    func testEveryDepartmentHasAnExistingIcon() {
        for category in ShoppingCategory.allCases {
            XCTAssertNotNil(UIImage(systemName: category.icon), "\(category.title): \(category.icon)")
        }
    }

    func testOwnChoiceBeatsDetectionAndIsRemembered() throws {
        let container = try TestStore.inMemory()
        let context = ModelContext(container)
        let listID = UUID()

        let first = try XCTUnwrap(ShoppingListEditing.add(name: "Hafermilch", quantity: 1, unit: "l", to: listID, in: context))
        XCTAssertEqual(first.category(history: []), .dairy)

        ShoppingListEditing.setCategory(.drinks, for: first, in: context)
        try context.save()
        XCTAssertEqual(first.category(history: []), .drinks)

        // Ein später neu angelegter Artikel gleichen Namens übernimmt die Wahl.
        first.update(isCompleted: true)
        let second = try XCTUnwrap(ShoppingListEditing.add(name: "hafermilch", quantity: 1, unit: "l", to: listID, in: context))
        let history = try context.fetch(FetchDescriptor<ShoppingListItemHistory>())
        XCTAssertEqual(second.category(history: history), .drinks)

        ShoppingListEditing.setCategory(nil, for: second, in: context)
        let afterReset = try context.fetch(FetchDescriptor<ShoppingListItemHistory>())
        XCTAssertEqual(second.category(history: afterReset), .dairy)
    }

    // MARK: Zusammenführen

    func testSameItemIsMergedAndUnitsAreConverted() throws {
        let container = try TestStore.inMemory()
        let context = ModelContext(container)
        let listID = UUID()

        ShoppingListEditing.add(name: "Zwiebeln", quantity: 2, unit: "Stück", to: listID, in: context)
        ShoppingListEditing.add(name: "zwiebeln", quantity: 3, unit: "Stück", to: listID, in: context)
        ShoppingListEditing.add(name: "Mehl", quantity: 200, unit: "g", to: listID, in: context)
        ShoppingListEditing.add(name: "Mehl", quantity: 1, unit: "kg", to: listID, in: context)
        ShoppingListEditing.add(name: "Zwiebeln", quantity: 500, unit: "g", to: listID, in: context)
        try context.save()

        let items = try context.fetch(FetchDescriptor<ShoppingListItem>())
        func summary(_ name: String) -> [String] {
            items.filter { $0.name.lowercased() == name }.map { "\($0.quantity) \($0.unit)" }.sorted()
        }
        XCTAssertEqual(summary("zwiebeln"), ["5.0 Stück", "500.0 g"])
        XCTAssertEqual(summary("mehl"), ["1.2 kg"])
    }

    func testCompletedItemsAreNotMergedIntoNewOnes() throws {
        let container = try TestStore.inMemory()
        let context = ModelContext(container)
        let listID = UUID()

        let done = try XCTUnwrap(ShoppingListEditing.add(name: "Milch", quantity: 1, unit: "l", to: listID, in: context))
        done.update(isCompleted: true)
        let again = try XCTUnwrap(ShoppingListEditing.add(name: "Milch", quantity: 1, unit: "l", to: listID, in: context))
        XCTAssertNotEqual(done.id, again.id)
        XCTAssertFalse(again.isCompleted)
    }

    func testQuantitiesOnlyMergeWhenUnitsFit() {
        XCTAssertEqual(ShoppingQuantity.merged((500, "g"), (700, "g"))?.amount, 1200)
        let kilo = ShoppingQuantity.merged((500, "g"), (700, "g"))
        XCTAssertEqual(kilo?.unit, "g")
        let mixed = ShoppingQuantity.merged((500, "g"), (1, "kg"))
        XCTAssertEqual(mixed?.amount ?? 0, 1.5, accuracy: 0.0001)
        XCTAssertEqual(mixed?.unit, "kg")
        let liters = ShoppingQuantity.merged((250, "ml"), (1, "l"))
        XCTAssertEqual(liters?.amount ?? 0, 1.25, accuracy: 0.0001)
        XCTAssertEqual(liters?.unit, "l")
        XCTAssertNil(ShoppingQuantity.merged((2, "Stück"), (500, "g")))
        XCTAssertNil(ShoppingQuantity.merged((1, "l"), (1, "kg")))
    }

    // MARK: Vorschläge und Brüche

    func testSuggestionsComeFromHistoryAndListWithoutDuplicates() {
        let listID = UUID()
        let old = ShoppingListItemHistory(listID: listID, name: "Tomatenmark")
        old.lastUsedAt = .now.addingTimeInterval(-100)
        let recent = ShoppingListItemHistory(listID: listID, name: "Tomaten")
        let otherList = ShoppingListItemHistory(listID: UUID(), name: "Tomatensaft")
        let onList = ShoppingListItem(listID: listID, name: "Cocktailtomaten")
        let same = ShoppingListItem(listID: listID, name: "tomatenmark")

        let names = ShoppingSuggestions.names(
            matching: "tomat",
            listID: listID,
            history: [old, recent, otherList],
            items: [onList, same]
        )
        XCTAssertEqual(names, ["Tomaten", "Tomatenmark", "Cocktailtomaten"])
        XCTAssertTrue(ShoppingSuggestions.names(matching: "", listID: listID, history: [recent], items: []).isEmpty)
    }

    func testRecipeQuantitiesWithFractionsAreRead() {
        let expected: [(String, Double?)] = [
            ("1/2", 0.5), ("1 1/2", 1.5), ("1½", 1.5), ("½", 0.5), ("¾", 0.75), ("1,5", 1.5),
            ("2-3", 2), ("2 – 3", 2), ("200", 200), ("1.000", 1000), ("", nil), ("eine Prise", nil), ("1/0", nil),
        ]
        for (text, value) in expected {
            XCTAssertEqual(NutritionNumberParser.parseQuantity(text), value, "„\(text)“")
        }
    }

    func testQuickEntryUnderstandsThousandsAndUnits() {
        let flour = QuickShoppingEntry("1.000 g Mehl")
        XCTAssertEqual(flour.quantity, 1000)
        XCTAssertEqual(flour.unit, "g")
        XCTAssertEqual(flour.name, "Mehl")
        let plain = QuickShoppingEntry("Tomaten")
        XCTAssertEqual(plain.name, "Tomaten")
        XCTAssertEqual(plain.quantity, 1)
    }

    // MARK: Dauerartikel

    func testStaplesComeBackWithTheirAmountAndOnlyWhenMissing() throws {
        let container = try TestStore.inMemory()
        let context = ModelContext(container)
        let listID = UUID()

        let milk = try XCTUnwrap(ShoppingListEditing.add(name: "Milch", quantity: 2, unit: "l", to: listID, in: context))
        let bread = try XCTUnwrap(ShoppingListEditing.add(name: "Brot", quantity: 1, unit: "Stück", to: listID, in: context))
        ShoppingListEditing.setStaple(true, for: milk, in: context)
        ShoppingListEditing.setStaple(true, for: bread, in: context)
        try context.save()

        func missing() throws -> [String] {
            let history = try context.fetch(FetchDescriptor<ShoppingListItemHistory>())
            let items = try context.fetch(FetchDescriptor<ShoppingListItem>())
            return ShoppingListEditing.missingStaples(listID: listID, history: history, items: items).map(\.name)
        }

        // Beide stehen auf der Liste: nichts fehlt.
        XCTAssertEqual(try missing(), [])

        // Milch wird entfernt: sie erscheint als Dauerartikel.
        context.delete(milk)
        try context.save()
        XCTAssertEqual(try missing(), ["Milch"])

        // Ein Tipp setzt sie mit der gemerkten Menge zurück auf die Liste.
        let entry = try XCTUnwrap(context.fetch(FetchDescriptor<ShoppingListItemHistory>()).first { $0.name == "Milch" })
        let added = try XCTUnwrap(ShoppingListEditing.addStaple(entry, in: context))
        XCTAssertEqual(added.quantity, 2)
        XCTAssertEqual(added.unit, "l")
        try context.save()
        XCTAssertEqual(try missing(), [])

        // Ein erledigter Artikel gilt als vorhanden und wird nicht erneut angeboten.
        bread.update(isCompleted: true)
        XCTAssertEqual(try missing(), [])

        // Zurücknehmen entfernt den Dauerartikel.
        ShoppingListEditing.setStaple(false, for: added, in: context)
        context.delete(added)
        try context.save()
        XCTAssertEqual(try missing(), [])
    }
}
