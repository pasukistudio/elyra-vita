#if DEBUG
import Foundation
import SwiftData

/// Beispieldaten für Bildschirmfotos mehrerer Aufgaben- und Einkaufslisten.
/// Nur mit Speicher im Arbeitsspeicher (`--uitest-in-memory`) und
/// `--demo-todo-lists`; in Release-Builds gibt es das nicht.
@MainActor
enum TodoListDemo {
    static let launchArgument = "--demo-todo-lists"

    static func seedIfRequested(_ result: Result<ModelContainer, Error>) {
        guard AppModelContainer.usesInMemoryStore,
              ProcessInfo.processInfo.arguments.contains(launchArgument),
              case let .success(container) = result else { return }
        let context = container.mainContext
        let lists: [(String, [String])] = [
            ("Arbeit", ["Angebot schicken", "Rechnung prüfen", "Termin vorbereiten"]),
            ("Garten", ["Hecke schneiden", "Rasen mähen"]),
            ("Urlaub", ["Koffer packen", "Pässe suchen", "Katzensitter fragen", "Reiseapotheke"]),
            ("Aufgaben", ["Paket abholen"]),
        ]
        for (offset, entry) in lists.enumerated() {
            let list = TodoList(name: entry.0)
            // Ältere zuerst anlegen: der Tab zeigt neueste oben.
            list.createdAt = Date.now.addingTimeInterval(Double(offset - lists.count) * 60)
            context.insert(list)
            for (order, title) in entry.1.enumerated() {
                let task = TodoTask(listID: list.id, title: title, sortOrder: order)
                // Eine ist heute dran und steht damit auch auf Heute.
                if title == "Paket abholen" { task.dueDate = .now }
                context.insert(task)
            }
        }
        let weekly = ShoppingList(name: "Wocheneinkauf")
        context.insert(weekly)
        let pharmacy = ShoppingList(name: "Drogerie")
        pharmacy.createdAt = Date.now.addingTimeInterval(-60)
        context.insert(pharmacy)
        let groceries: [(String, Double, String)] = [
            ("Tomaten", 500, "g"), ("Bananen", 6, "Stück"), ("Brot", 1, "Stück"), ("Milch", 2, "l"),
            ("Joghurt", 4, "Stück"), ("Hähnchenbrust", 600, "g"), ("Erbsen tiefgekühlt", 1, "Packung"),
            ("Nudeln", 500, "g"), ("Apfelsaft", 1, "l"), ("Schokolade", 2, "Stück"), ("Spülmittel", 1, "Stück"),
        ]
        for (order, entry) in groceries.enumerated() {
            let item = ShoppingListItem(
                listID: weekly.id, name: entry.0, quantity: entry.1, unit: entry.2, sortOrder: order
            )
            if order == 0 { item.note = "Kirschtomaten" }
            if [2, 7, 9].contains(order) { item.update(isCompleted: true) }
            context.insert(item)
        }
        context.insert(ShoppingListItem(listID: pharmacy.id, name: "Zahnpasta"))
        let coffee = ShoppingListItemHistory(listID: weekly.id, name: "Kaffee")
        coffee.isStaple = true
        context.insert(coffee)
        UserDefaults.standard.set(true, forKey: TodoDefaultList.handledKey)
        try? context.save()
    }
}
#endif
