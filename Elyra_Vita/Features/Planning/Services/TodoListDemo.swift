#if DEBUG
import Foundation
import SwiftData

/// Beispieldaten für Bildschirmfotos mehrerer Aufgabenlisten (Einklappen,
/// Ordnen). Nur mit Speicher im Arbeitsspeicher (`--uitest-in-memory`) und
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
            // Ältere zuerst anlegen: die Planungsseite zeigt neueste oben.
            list.createdAt = Date.now.addingTimeInterval(Double(offset - lists.count) * 60)
            context.insert(list)
            for (order, title) in entry.1.enumerated() {
                context.insert(TodoTask(listID: list.id, title: title, sortOrder: order))
            }
        }
        UserDefaults.standard.set(true, forKey: TodoDefaultList.handledKey)
        try? context.save()
    }
}
#endif
