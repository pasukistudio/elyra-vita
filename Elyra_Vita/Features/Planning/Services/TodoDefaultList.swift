import Foundation
import SwiftData

/// Standardliste „Aufgaben“: Öffnet man die Aufgaben zum ersten Mal und gibt
/// es noch gar keine Liste, legt die App sie an, damit man sofort eine Aufgabe
/// eintippen kann.
///
/// Regel (siehe `decision`): höchstens einmal je Gerät, gemerkt in
/// UserDefaults. Gibt es beim ersten Öffnen schon eine Liste (eigene, geteilte
/// oder vom Abgleich), ist die Sache damit erledigt; wer später alle Listen
/// löscht, bekommt keine zurück. Mit Konto wartet die Anlage, bis in dieser
/// Sitzung ein Abgleich fertig ist, sonst käme sie vor den Listen vom Server.
/// Legen zwei Geräte trotzdem je eine an (zum Beispiel beide vor dem Anmelden),
/// entfernt `removeRedundant` nach dem Abgleich die überzählige, solange sie
/// noch unberührt ist.
enum TodoDefaultList {
    static let name = "Aufgaben"
    /// Gesetzt, sobald die Aufgaben einmal geöffnet wurden: mit oder ohne neue Liste.
    static let handledKey = "todoDefaultList.handled"
    /// ID der hier angelegten Standardliste, solange sie unberührt sein kann.
    static let listIDKey = "todoDefaultList.id"

    enum Decision: Equatable {
        /// Jetzt anlegen.
        case create
        /// Noch nicht: Mit Konto kommt erst der Abgleich.
        case wait
        /// Nie (mehr): schon erledigt oder es gibt Listen.
        case skip
    }

    static func decision(alreadyHandled: Bool, hasLists: Bool, isSignedIn: Bool, hasSynced: Bool) -> Decision {
        if alreadyHandled || hasLists { return .skip }
        if isSignedIn, !hasSynced { return .wait }
        return .create
    }

    /// Beim Öffnen der Aufgaben. Gibt die neue Liste zurück, falls eine angelegt wurde.
    @MainActor
    @discardableResult
    static func createIfNeeded(
        in context: ModelContext,
        defaults: UserDefaults = .standard,
        isSignedIn: Bool,
        hasSynced: Bool
    ) -> TodoList? {
        let alreadyHandled = defaults.bool(forKey: handledKey)
        guard !alreadyHandled else { return nil }
        let hasLists = ((try? context.fetchCount(FetchDescriptor<TodoList>())) ?? 1) > 0
        switch decision(alreadyHandled: alreadyHandled, hasLists: hasLists, isSignedIn: isSignedIn, hasSynced: hasSynced) {
        case .wait:
            return nil
        case .skip:
            defaults.set(true, forKey: handledKey)
            return nil
        case .create:
            let list = TodoList(name: name)
            context.insert(list)
            guard PersistenceErrorReporter.save(context, operation: "Standardliste anlegen") else { return nil }
            defaults.set(true, forKey: handledKey)
            defaults.set(list.id.uuidString, forKey: listIDKey)
            return list
        }
    }

    // MARK: - Doppelte Standardliste

    /// Was die Regel von einer Liste wissen muss.
    struct ListInfo: Equatable {
        let id: UUID
        let name: String
        let hasTasks: Bool
        let isShared: Bool
        let countsPoints: Bool

        /// So, wie die App sie angelegt hat: Name unverändert, leer, nicht geteilt.
        var isUntouchedDefault: Bool {
            isDefaultName && !hasTasks && !isShared && !countsPoints
        }

        var isDefaultName: Bool {
            name.trimmingCharacters(in: .whitespacesAndNewlines)
                .compare(TodoDefaultList.name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
    }

    /// Ob die hier angelegte Standardliste `own` überzählig ist: Sie ist noch
    /// unberührt, und es gibt eine weitere Liste „Aufgaben“. Ist auch die andere
    /// unberührt, bleibt die mit der kleineren ID; so entfernt von zwei Geräten
    /// genau eines seine, und es bleibt immer eine stehen.
    static func isRedundant(own: UUID, lists: [ListInfo]) -> Bool {
        guard let mine = lists.first(where: { $0.id == own }), mine.isUntouchedDefault else { return false }
        return lists.contains { other in
            guard other.id != own, other.isDefaultName else { return false }
            return !other.isUntouchedDefault || other.id.uuidString < own.uuidString
        }
    }

    /// Nach einem Abgleich: entfernt die hier angelegte Standardliste, wenn sie
    /// überzählig ist. Der Abgleich trägt die Löschung danach zum Server.
    @MainActor
    @discardableResult
    static func removeRedundant(
        in context: ModelContext,
        defaults: UserDefaults = .standard,
        isShared: (UUID) -> Bool
    ) -> Bool {
        guard let raw = defaults.string(forKey: listIDKey), let own = UUID(uuidString: raw) else { return false }
        guard let lists = try? context.fetch(FetchDescriptor<TodoList>()),
              let mine = lists.first(where: { $0.id == own }) else {
            // Gelöscht oder nicht mehr da: nichts mehr zu beobachten.
            defaults.removeObject(forKey: listIDKey)
            return false
        }
        let tasks = (try? context.fetch(FetchDescriptor<TodoTask>())) ?? []
        let withTasks = Set(tasks.map(\.listID))
        let infos = lists.map {
            ListInfo(id: $0.id, name: $0.name, hasTasks: withTasks.contains($0.id),
                     isShared: isShared($0.id), countsPoints: $0.countsPoints)
        }
        guard let ownInfo = infos.first(where: { $0.id == own }) else { return false }
        guard ownInfo.isUntouchedDefault else {
            // Benutzt, umbenannt oder geteilt: gehört jetzt der Person.
            defaults.removeObject(forKey: listIDKey)
            return false
        }
        guard isRedundant(own: own, lists: infos) else { return false }
        context.delete(mine)
        guard PersistenceErrorReporter.save(context, operation: "Doppelte Standardliste entfernen") else { return false }
        defaults.removeObject(forKey: listIDKey)
        return true
    }
}
