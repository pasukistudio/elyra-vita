import Foundation

/// Eigene Reihenfolge der Aufgabenlisten, in der Auswahl und auf der Uhr.
///
/// Sie gilt nur auf diesem Gerät und für die Person, die es benutzt: Die
/// Listen haben auf dem Server kein Feld für die Reihenfolge, und wie jemand
/// seine Seite ordnet, soll anderen im Haushalt nichts umstellen. Gespeichert
/// wird als Text in UserDefaults (`@AppStorage`), je Liste die ID.
enum TodoListLayout {
    // Ohne Punkt: `@AppStorage` bemerkt sonst nicht, wenn Teilen den Wert ändert.
    static let orderKey = "todoListOrder"
    private static let formerOrderKey = "todoLists.order"

    /// Übernimmt einmalig die Reihenfolge früherer Versionen. Beim Start, bevor
    /// eine Ansicht oder die Uhr sie liest.
    static func adoptFormerOrder(in defaults: UserDefaults = .standard) {
        guard let former = defaults.string(forKey: formerOrderKey) else { return }
        if defaults.string(forKey: orderKey) == nil { defaults.set(former, forKey: orderKey) }
        defaults.removeObject(forKey: formerOrderKey)
    }

    // MARK: - Reihenfolge

    /// Ordnet Listen nach der gemerkten Reihenfolge. Listen, die dort noch fehlen
    /// (neu angelegt, vom Haushalt geteilt), stehen oben in ihrer bisherigen
    /// Reihenfolge, damit eine neue Liste nicht unten verschwindet.
    static func ordered<Item>(_ items: [Item], order: [UUID], id: (Item) -> UUID) -> [Item] {
        let position = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let unknown = items.filter { position[id($0)] == nil }
        let known = items.filter { position[id($0)] != nil }
            .sorted { position[id($0)]! < position[id($1)]! }
        return unknown + known
    }

    /// Neue Reihenfolge nach Ziehen (`onMove`) in der angezeigten Liste.
    static func moving(_ ids: [UUID], from source: IndexSet, to destination: Int) -> [UUID] {
        var result = ids
        let moved = source.sorted().map { result[$0] }
        for index in source.sorted(by: >) {
            result.remove(at: index)
        }
        let insertAt = destination - source.filter { $0 < destination }.count
        result.insert(contentsOf: moved, at: min(max(insertAt, 0), result.count))
        return result
    }

    /// Eine Liste um `offset` Plätze verschieben (VoiceOver).
    /// Am Rand bleibt alles, wie es ist.
    static func moving(_ ids: [UUID], id: UUID, by offset: Int) -> [UUID] {
        guard let index = ids.firstIndex(of: id) else { return ids }
        let target = index + offset
        guard ids.indices.contains(target), target != index else { return ids }
        var result = ids
        result.remove(at: index)
        result.insert(id, at: target)
        return result
    }

    // MARK: - Speichern

    static func decode(_ raw: String) -> [UUID] {
        raw.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
    }

    static func encode(_ ids: some Sequence<UUID>) -> String {
        ids.map(\.uuidString).joined(separator: ",")
    }

    /// Gemerkte Reihenfolge aus den Einstellungen, für Stellen ohne `@AppStorage`.
    static func storedOrder(in defaults: UserDefaults = .standard) -> [UUID] {
        decode(defaults.string(forKey: orderKey) ?? "")
    }
}
