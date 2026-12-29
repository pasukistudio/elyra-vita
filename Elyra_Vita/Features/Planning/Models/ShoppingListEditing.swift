import Foundation
import SwiftData

// MARK: - ShoppingQuantity

/// Rechnet Mengen zusammen, wenn die Einheiten zueinander passen.
enum ShoppingQuantity {
    private enum Kind {
        case mass
        case volume
    }

    private static func conversion(for unit: String) -> (kind: Kind, factor: Double)? {
        switch unit.trimmingCharacters(in: .whitespaces).lowercased() {
        case "g": (.mass, 1)
        case "kg": (.mass, 1000)
        case "ml": (.volume, 1)
        case "l": (.volume, 1000)
        default: nil
        }
    }

    /// Zählt zwei Mengen zusammen. `nil`, wenn die Einheiten nicht zusammenpassen
    /// („2 Stück“ und „500 g“).
    static func merged(
        _ first: (amount: Double, unit: String),
        _ second: (amount: Double, unit: String)
    ) -> (amount: Double, unit: String)? {
        if first.unit.caseInsensitiveCompare(second.unit) == .orderedSame {
            return (first.amount + second.amount, first.unit)
        }
        guard let one = conversion(for: first.unit),
              let two = conversion(for: second.unit),
              one.kind == two.kind else { return nil }

        let base = first.amount * one.factor + second.amount * two.factor
        switch one.kind {
        case .mass: return base >= 1000 ? (base / 1000, "kg") : (base, "g")
        case .volume: return base >= 1000 ? (base / 1000, "l") : (base, "ml")
        }
    }
}

// MARK: - ShoppingSuggestions

enum ShoppingSuggestions {
    /// Frühere Namen, die zur Eingabe passen: zuletzt benutzte zuerst, dann
    /// Artikel, die gerade auf der Liste stehen.
    static func names(
        matching query: String,
        listID: UUID,
        history: [ShoppingListItemHistory],
        items: [ShoppingListItem],
        excluding excludedID: UUID? = nil
    ) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        func matches(_ candidate: String) -> Bool {
            candidate.localizedCaseInsensitiveContains(trimmed)
                && candidate.compare(trimmed, options: .caseInsensitive) != .orderedSame
        }

        let historyNames = history
            .filter { $0.listID == listID && matches($0.name) }
            .sorted { $0.lastUsedAt > $1.lastUsedAt }
            .map(\.name)
        let activeNames = items
            .filter { $0.listID == listID && $0.id != excludedID && matches($0.name) }
            .map(\.name)

        var seen = Set<String>()
        return (historyNames + activeNames)
            .filter { seen.insert(ShoppingText.key($0)).inserted }
            .prefix(5)
            .map { $0 }
    }
}

// MARK: - ShoppingListGroups

/// Offene Artikel nach Abteilung und die im Wagen.
struct ShoppingListGroups {
    struct Group {
        let category: ShoppingCategory
        let items: [ShoppingListItem]
    }

    /// Nur Abteilungen mit offenen Artikeln, in fester Reihenfolge.
    let open: [Group]
    /// Erledigte in Anzeigereihenfolge.
    let completed: [ShoppingListItem]

    /// `staying`: gerade abgehakt, bleibt noch kurz an seinem Platz.
    init(items: [ShoppingListItem], history: [ShoppingListItemHistory], staying: Set<UUID> = []) {
        func isOpen(_ item: ShoppingListItem) -> Bool { !item.isCompleted || staying.contains(item.id) }
        let sorted = items.sorted(by: ShoppingListItem.isInDisplayOrder)
        let grouped = Dictionary(grouping: sorted.filter(isOpen)) { $0.category(history: history) }
        open = ShoppingCategory.allCases.compactMap { category in
            guard let members = grouped[category], !members.isEmpty else { return nil }
            return Group(category: category, items: members)
        }
        completed = sorted.filter { !isOpen($0) }
    }

    /// Kopf der Seite: „3 von 11 im Wagen“.
    static func headline(inCart: Int, total: Int) -> String {
        if total == 0 { return "Die Liste ist leer" }
        return inCart == total ? "Alles im Wagen" : "\(inCart) von \(total) im Wagen"
    }
}

// MARK: - ShoppingListEditing

enum ShoppingListEditing {
    /// Abhaken oder zurücknehmen. Die Liste gilt als geändert: Uhr und Rezepte
    /// wählen die zuletzt geänderten Listen.
    @MainActor
    static func toggle(_ item: ShoppingListItem, in list: ShoppingList, context: ModelContext) {
        item.update(isCompleted: !item.isCompleted)
        list.updatedAt = .now
        PersistenceErrorReporter.save(context, operation: "Einkaufsartikel aktualisieren")
    }

    /// Löscht Artikel, die an einem früheren Tag abgehakt wurden. `true`, wenn
    /// etwas zu löschen war; gespeichert wird dann gleich.
    @MainActor
    @discardableResult
    static func removeCompletedFromPreviousDays(
        _ items: [ShoppingListItem], in context: ModelContext, now: Date = .now, beforeSaving: () -> Void = {}
    ) -> Bool {
        let outdated = items.filter { $0.shouldBeRemoved(on: now) }
        guard !outdated.isEmpty else { return false }
        outdated.forEach(context.delete)
        beforeSaving()
        PersistenceErrorReporter.save(context, operation: "Erledigte Einkaufsartikel entfernen")
        return true
    }

    /// Legt einen Artikel an. Steht derselbe Artikel schon offen auf der Liste
    /// und passen die Einheiten zusammen, werden die Mengen addiert.
    @discardableResult
    static func add(
        name: String,
        quantity: Double,
        unit: String,
        note: String = "",
        to listID: UUID,
        in context: ModelContext
    ) -> ShoppingListItem? {
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedName.isEmpty else { return nil }
        // Menge 0 oder darunter (zum Beispiel „0 Milch“) zählt als ein Stück der Einheit.
        let quantity = quantity > 0 ? quantity : 1

        let items = (try? context.fetch(FetchDescriptor<ShoppingListItem>(
            predicate: #Predicate { $0.listID == listID }
        ))) ?? []
        remember(cleanedName, listID: listID, in: context)

        let key = ShoppingText.key(cleanedName)
        for existing in items where !existing.isCompleted && ShoppingText.key(existing.name) == key {
            if let total = ShoppingQuantity.merged(
                (existing.quantity, existing.unit),
                (quantity, unit)
            ) {
                existing.update(quantity: total.amount, unit: total.unit)
                return existing
            }
        }

        let item = ShoppingListItem(
            listID: listID,
            name: cleanedName,
            quantity: quantity,
            unit: unit,
            note: note,
            sortOrder: (items.map(\.sortOrder).max() ?? -1) + 1
        )
        context.insert(item)
        if SharedLists.isShared(listID) { ListNews.shared.addedHere(item.id, to: listID) }
        return item
    }

    /// Merkt sich den Namen für spätere Vorschläge.
    static func remember(_ name: String, listID: UUID, in context: ModelContext) {
        let key = ShoppingText.key(name)
        let history = (try? context.fetch(FetchDescriptor<ShoppingListItemHistory>(
            predicate: #Predicate { $0.listID == listID }
        ))) ?? []
        if let known = history.first(where: { ShoppingText.key($0.name) == key }) {
            known.markUsed()
        } else {
            context.insert(ShoppingListItemHistory(listID: listID, name: name))
        }
    }

    /// Setzt die Abteilung eines Artikels und merkt sie für denselben Namen.
    /// `nil` stellt die automatische Erkennung wieder her.
    static func setCategory(
        _ category: ShoppingCategory?,
        for item: ShoppingListItem,
        in context: ModelContext
    ) {
        item.categoryRawValue = category?.rawValue ?? ""
        item.updatedAt = .now
        let listID = item.listID
        let key = ShoppingText.key(item.name)
        let history = (try? context.fetch(FetchDescriptor<ShoppingListItemHistory>(
            predicate: #Predicate { $0.listID == listID }
        ))) ?? []
        if let known = history.first(where: { ShoppingText.key($0.name) == key }) {
            known.categoryRawValue = category?.rawValue ?? ""
            known.updatedAt = .now
        } else if let category {
            let entry = ShoppingListItemHistory(listID: listID, name: item.name)
            entry.categoryRawValue = category.rawValue
            context.insert(entry)
        }
    }

    // MARK: - Dauerartikel

    /// Merkt einen Artikel mit seiner Menge als Dauerartikel (oder nimmt ihn zurück).
    static func setStaple(_ isStaple: Bool, for item: ShoppingListItem, in context: ModelContext) {
        let listID = item.listID
        let key = ShoppingText.key(item.name)
        let history = (try? context.fetch(FetchDescriptor<ShoppingListItemHistory>(
            predicate: #Predicate { $0.listID == listID }
        ))) ?? []
        let entry: ShoppingListItemHistory
        if let known = history.first(where: { ShoppingText.key($0.name) == key }) {
            entry = known
        } else {
            entry = ShoppingListItemHistory(listID: listID, name: item.name)
            context.insert(entry)
        }
        setStaple(isStaple, on: entry, quantity: item.quantity, unit: item.unit)
    }

    static func setStaple(_ isStaple: Bool, on entry: ShoppingListItemHistory, quantity: Double, unit: String) {
        entry.isStaple = isStaple
        if isStaple {
            entry.stapleQuantity = quantity
            entry.stapleUnit = unit
        }
        entry.updatedAt = .now
    }

    /// Dauerartikel, die gerade nicht auf der Liste stehen (weder offen noch erledigt).
    static func missingStaples(
        listID: UUID,
        history: [ShoppingListItemHistory],
        items: [ShoppingListItem]
    ) -> [ShoppingListItemHistory] {
        let present = Set(items.filter { $0.listID == listID }.map { ShoppingText.key($0.name) })
        return history
            .filter { $0.listID == listID && $0.isStaple && !present.contains(ShoppingText.key($0.name)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Setzt einen Dauerartikel mit der gemerkten Menge auf die Liste.
    @discardableResult
    static func addStaple(_ entry: ShoppingListItemHistory, in context: ModelContext) -> ShoppingListItem? {
        add(name: entry.name, quantity: entry.stapleQuantity, unit: entry.stapleUnit, to: entry.listID, in: context)
    }
}
