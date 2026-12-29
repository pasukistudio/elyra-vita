import Foundation
import SwiftData

/// Setzt Zutaten auf eine Einkaufsliste und nimmt genau diese wieder zurück.
/// Steht ein Artikel schon auf der Liste, kommt nur die Menge dazu; beim
/// Zurücknehmen geht auch nur sie wieder ab. Was danach jemand ergänzt, bleibt.
@MainActor
enum RecipeShopping {
    /// Was eine Zutat auf der Liste bewirkt hat.
    struct Line: Equatable {
        let ingredientID: UUID
        let itemID: UUID
        let name: String
        let note: String
        let amount: Double
        let unit: String
        /// Menge und Einheit davor; nil, wenn der Artikel neu ist.
        let previous: Quantity?
        /// Menge und Einheit danach.
        let result: Quantity
    }

    struct Quantity: Equatable {
        var amount: Double
        var unit: String
    }

    struct Addition: Equatable {
        let listID: UUID
        /// Die Liste gab es vorher nicht.
        let createdList: Bool
        let lines: [Line]
    }

    /// Zutaten, die noch zu kaufen sind: mit Namen, nicht abgehakt und nicht
    /// schon in diesem Besuch auf die Liste gesetzt.
    static func missing(
        _ ingredients: [RecipeIngredient], checked: Set<UUID>, added: Set<UUID> = []
    ) -> [RecipeIngredient] {
        ingredients.filter {
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !checked.contains($0.id) && !added.contains($0.id)
        }
    }

    /// Ohne `list` entsteht eine neue Einkaufsliste. nil, wenn nichts dazukam
    /// oder das Speichern scheiterte.
    static func add(
        _ ingredients: [RecipeIngredient], baseServings: Int, servings: Int, to list: ShoppingList?,
        in context: ModelContext
    ) -> Addition? {
        guard !ingredients.isEmpty else { return nil }
        let target = list ?? ShoppingList(name: "Einkaufsliste")
        if list == nil { context.insert(target) }
        let listID = target.id
        var open = Dictionary(
            ((try? context.fetch(FetchDescriptor<ShoppingListItem>(predicate: #Predicate { $0.listID == listID }))) ?? [])
                .map { ($0.id, Quantity(amount: $0.quantity, unit: $0.unit)) },
            uniquingKeysWith: { first, _ in first }
        )
        var lines: [Line] = []
        for ingredient in ingredients {
            let unit = ingredient.unit.isEmpty ? "Stück" : ingredient.unit
            let quantity = RecipeAmountScaler.quantity(ingredient.amount, from: baseServings, to: servings)
            // Wie `ShoppingListEditing.add`: Menge 0 zählt als ein Stück der Einheit.
            let amount = quantity > 0 ? quantity : 1
            guard let item = ShoppingListEditing.add(
                name: ingredient.name, quantity: amount, unit: unit, to: listID, in: context
            ) else { continue }
            let result = Quantity(amount: item.quantity, unit: item.unit)
            lines.append(Line(
                ingredientID: ingredient.id, itemID: item.id, name: item.name, note: item.note,
                amount: amount, unit: unit, previous: open[item.id], result: result
            ))
            open[item.id] = result
        }
        target.updatedAt = .now
        guard !lines.isEmpty,
              PersistenceErrorReporter.save(context, operation: "Rezeptzutaten zur Einkaufsliste hinzufügen") else {
            return nil
        }
        return Addition(listID: listID, createdList: list == nil, lines: lines)
    }

    static func undo(_ addition: Addition, in context: ModelContext) {
        let listID = addition.listID
        let items = (try? context.fetch(FetchDescriptor<ShoppingListItem>(
            predicate: #Predicate { $0.listID == listID }
        ))) ?? []
        var byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Rückwärts, falls dieselbe Zutat zweimal im Rezept steht.
        for line in addition.lines.reversed() {
            // Schon im Wagen: Das nimmt niemand mehr zurück.
            guard let item = byID[line.itemID], !item.isCompleted else { continue }
            switch remainder(of: line, in: item) {
            case .keep:
                continue
            case .remove:
                context.delete(item)
                byID[line.itemID] = nil
            case let .change(quantity):
                item.update(quantity: quantity.amount, unit: quantity.unit)
            }
        }
        if let list = try? context.fetch(FetchDescriptor<ShoppingList>(predicate: #Predicate { $0.id == listID })).first {
            if addition.createdList, byID.isEmpty {
                try? ListDeletion.delete(list, in: context)
            } else {
                list.updatedAt = .now
            }
        }
        PersistenceErrorReporter.save(context, operation: "Rezeptzutaten von der Einkaufsliste nehmen")
    }

    private enum Remainder {
        case keep, remove
        case change(Quantity)
    }

    private static func remainder(of line: Line, in item: ShoppingListItem) -> Remainder {
        let current = Quantity(amount: item.quantity, unit: item.unit)
        let isUntouched = current == line.result && item.name == line.name && item.note == line.note
        if isUntouched {
            return line.previous.map(Remainder.change) ?? .remove
        }
        // Seitdem geändert: nur die eigene Menge abziehen, wenn dabei etwas übrig bleibt.
        guard let rest = ShoppingQuantity.merged((current.amount, current.unit), (-line.amount, line.unit)),
              rest.amount > 0.0001 else { return .keep }
        return .change(Quantity(amount: rest.amount, unit: rest.unit))
    }
}
