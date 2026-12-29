import Foundation
import SwiftData

/// Welche Liste die Tabs „Aufgaben“ und „Einkauf“ zeigen: eine je Seite,
/// gemerkt nur auf diesem Gerät.
///
/// Eine Liste kann jederzeit verschwinden (gelöscht, Haushalt verlassen, auf
/// einem anderen Gerät geteilt). Dann gilt die erste vorhandene.
enum ListSelection {
    // Ohne Punkt: `@AppStorage` bemerkt sonst nicht, wenn `replace` den Wert ändert.
    static let tasksKey = "selectedTodoList"
    static let shoppingKey = "selectedShoppingList"

    /// Die gemerkte Liste, sonst die erste; nil nur ohne Listen.
    static func current<Item>(_ items: [Item], stored: String, id: (Item) -> UUID) -> Item? {
        let wanted = UUID(uuidString: stored)
        return items.first { id($0) == wanted } ?? items.first
    }

    /// Was nach einer Änderung der Listen gemerkt bleibt. Verschwindet die
    /// gewählte, gilt ab jetzt die gezeigte: Sonst wechselte die Seite von
    /// selbst, sobald eine neue Liste oben dazukommt. Nur eine geteilte Kopie
    /// darf noch fehlen, sie kommt erst mit dem Abgleich.
    static func remembered(stored: String, lists: [UUID]) -> String {
        if let known = UUID(uuidString: stored) {
            if lists.contains(known) {
                // Da: Verschwindet sie später, gilt wieder die gezeigte.
                awaited.remove(known)
                return stored
            }
            if awaited.contains(known) { return stored }
        }
        return lists.first?.uuidString ?? stored
    }

    /// Geteilte Kopien, die der Abgleich noch bringt.
    private static var awaited: Set<UUID> = []

    /// Teilen ersetzt eine Liste durch eine neue. Auswahl und eigene
    /// Reihenfolge zeigen danach auf die neue.
    static func replace(_ old: UUID, with new: UUID, in defaults: UserDefaults = .standard) {
        awaited.insert(new)
        for key in [tasksKey, shoppingKey] where UUID(uuidString: defaults.string(forKey: key) ?? "") == old {
            defaults.set(new.uuidString, forKey: key)
        }
        let order = TodoListLayout.storedOrder(in: defaults)
        if order.contains(old) {
            defaults.set(TodoListLayout.encode(order.map { $0 == old ? new : $0 }), forKey: TodoListLayout.orderKey)
        }
    }
}

// MARK: - Ziel einer Mitteilung

/// Was eine angetippte Mitteilung zeigen soll: den Tab und, soweit bekannt,
/// woran sich die passende Liste erkennen lässt.
struct NotificationTarget: Equatable {
    let section: AppSection
    /// Aufgaben, um die es geht (Erinnerung oder „Anna hat Wäsche gemacht“).
    var tasks: [UUID] = []
    /// Haushalt mit Neuem auf dem Einkauf. Die Liste selbst nennt der Server nicht.
    var household: UUID?
}

extension NotificationTarget {
    /// Die Aufgabenliste dazu; nil lässt die gezeigte stehen.
    static func taskList(for tasks: [UUID], in all: [TodoTask], lists: [TodoList], current: UUID?) -> UUID? {
        let owners = Dictionary(all.map { ($0.id, $0.listID) }, uniquingKeysWith: { first, _ in first })
        let known = Set(lists.map(\.id))
        if let list = tasks.lazy.compactMap({ owners[$0] }).first(where: known.contains) { return list }
        // Aufgabe noch nicht da: Um Punkte geht es nur in einer Liste, die sie zählt.
        if lists.contains(where: { $0.id == current && $0.countsPoints }) { return nil }
        return lists.first(where: \.countsPoints)?.id
    }

    /// Die Einkaufsliste dazu: geteilt mit diesem Haushalt, bei mehreren die
    /// mit dem neuesten offenen Artikel. nil lässt die gezeigte stehen.
    static func shoppingList(
        for household: UUID?, lists: [ShoppingList], items: [ShoppingListItem], sharedWith households: [UUID: UUID],
        current: UUID?
    ) -> UUID? {
        guard let household else { return nil }
        let shared = lists.map(\.id).filter { households[$0] == household }
        guard shared.count > 1 else { return shared.first }
        let newest = items
            .filter { !$0.isCompleted && shared.contains($0.listID) }
            .max { $0.createdAt < $1.createdAt }
        return newest?.listID ?? (shared.contains { $0 == current } ? nil : shared.first)
    }

    /// Wählt die passende Liste und liefert den gemerkten Wert danach.
    @MainActor
    @discardableResult
    func selectList(in context: ModelContext, defaults: UserDefaults = .standard) -> String {
        let key = section == .shopping ? ListSelection.shoppingKey : ListSelection.tasksKey
        let stored = defaults.string(forKey: key) ?? ""
        let current = UUID(uuidString: stored)
        let wanted: UUID?
        switch section {
        case .tasks:
            wanted = Self.taskList(
                for: tasks,
                in: (try? context.fetch(FetchDescriptor<TodoTask>())) ?? [],
                lists: TodoListLayout.ordered(
                    (try? context.fetch(FetchDescriptor(sortBy: TodoList.pageOrder))) ?? [],
                    order: TodoListLayout.storedOrder(in: defaults), id: \.id
                ),
                current: current
            )
        case .shopping:
            let lists = (try? context.fetch(FetchDescriptor(sortBy: ShoppingList.pageOrder))) ?? []
            // Ohne Treffer dieselbe Regel wie auf der Seite. Sonst sähe es nach dem
            // Abgleich so aus, als hätte jemand selbst eine andere Liste gewählt.
            wanted = Self.shoppingList(
                for: household,
                lists: lists,
                items: (try? context.fetch(FetchDescriptor<ShoppingListItem>())) ?? [],
                sharedWith: SyncCoordinator.shared.listHouseholds,
                current: current
            ) ?? UUID(uuidString: ListSelection.remembered(stored: stored, lists: lists.map(\.id)))
        case .overview, .habits, .recipes:
            wanted = nil
        }
        guard let wanted, wanted != current else { return stored }
        defaults.set(wanted.uuidString, forKey: key)
        return wanted.uuidString
    }
}

// MARK: - Grundreihenfolge

// Neueste oben und nicht nach Änderung: Abhaken setzt `updatedAt`, die Listen
// sollen dabei nicht springen.
extension TodoList {
    static var pageOrder: [SortDescriptor<TodoList>] {
        [SortDescriptor(\.createdAt, order: .reverse), SortDescriptor(\.name)]
    }
}

extension ShoppingList {
    static var pageOrder: [SortDescriptor<ShoppingList>] {
        [SortDescriptor(\.createdAt, order: .reverse), SortDescriptor(\.name)]
    }
}
