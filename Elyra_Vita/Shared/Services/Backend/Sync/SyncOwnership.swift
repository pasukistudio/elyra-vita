import Foundation
import SwiftData

/// Welche Zeile auf diesem Gerät zu welchem Konto gehört, wenn sich hier
/// mehrere anmelden (#262). Beim Abmelden wird es festgehalten, beim nächsten
/// Abgleich eingeteilt. Zeilen und Abgleichstand gehen immer zusammen: Fehlte
/// nur das eine, hielte der Abgleich die Zeilen für gelöscht und löschte sie
/// auch auf dem Server.
@MainActor
struct SyncOwnership {
    let store: SyncStateStore
    let user: UUID
    var defaults: UserDefaults = .standard

    private var me: String { SyncFormat.key(user) }

    // MARK: Anmelden

    /// Teilt ein, was hier liegt: Fremdes bleibt liegen und geht nicht in
    /// dieses Konto (`SyncState.ignored`). Ab dann gehören neue Zeilen ihm.
    func claim(_ state: inout SyncState, in context: ModelContext) throws {
        let owner = store.owner()
        let owners = store.rowOwners()
        let ignoredBefore = state.ignored
        let foreign = store.foreign().union(owners.ids.filter { $0.value != me }.keys)
        state.ignored.formUnion(foreign.filter { state.fingerprints[$0] == nil })
        if let owner, owner != me, !owners.isComplete {
            // Das frühere Konto hat sich nicht ordentlich abgemeldet: Was
            // dieses nicht kennt, könnte ihm gehören.
            for table in SyncTable.allCases {
                let keys = try SyncLocalStore.rows(of: table, in: context).keys.map { SyncState.key(table, $0) }
                state.ignored.formUnion(keys.filter { state.fingerprints[$0] == nil })
            }
        }
        let own = Set(owners.ids.filter { $0.value == me }.keys)
        try release(own, state: &state, in: context)
        if owner != me { try forgetMissing(state: &state, in: context) }
        if owner != me || state.ignored != ignoredBefore {
            // Erst die Einteilung, dann der Besitzer: Bricht es dazwischen ab,
            // teilt der nächste Lauf noch einmal ein.
            try store.save(state)
        }
        if owner != me { try store.saveOwner(user) }
        try store.removeForeign(own)
        try store.updateRowOwners {
            // Ab jetzt entsteht wieder Neues, das dort nicht steht.
            $0.isComplete = false
            // Das Eigene steht nun im Abgleichstand; nur Gewohnheiten können
            // dort fehlen (vom Server gelöscht).
            $0.remove { key, owner in owner == me && !SyncState.isHabit(key) }
        }
    }

    /// Eigenes ist nie fremd, auch wenn ein anderes Konto dazwischen angemeldet
    /// war oder gelöscht wurde. Haken folgen ihrer Gewohnheit.
    private func release(_ own: Set<String>, state: inout SyncState, in context: ModelContext) throws {
        guard !own.isEmpty, !state.ignored.isEmpty else { return }
        state.ignored.subtract(own)
        let prefix = "\(SyncTable.habitCompletions.rawValue)/"
        guard state.ignored.contains(where: { $0.hasPrefix(prefix) }) else { return }
        for (id, row) in try SyncLocalStore.rows(of: .habitCompletions, in: context) {
            guard let habit = row.uuid("habit_id"),
                  own.contains(SyncState.key(.habits, SyncFormat.key(habit))) else { continue }
            state.ignored.remove(SyncState.key(.habitCompletions, id))
        }
    }

    /// Seit diesem Konto war hier ein anderes angemeldet. Was seitdem fehlt, hat
    /// vielleicht jenes entfernt: Es kommt vom Server zurück, statt dort
    /// gelöscht zu werden.
    private func forgetMissing(state: inout SyncState, in context: ModelContext) throws {
        state.completionCursors = state.completionCursors.mapValues { _ in 0 }
        guard !state.fingerprints.isEmpty else { return }
        for group in SyncTableGroup.allCases {
            var isMissing = false
            for table in group.tables {
                let prefix = "\(table.rawValue)/"
                let known = state.fingerprints.keys.filter { $0.hasPrefix(prefix) }
                guard !known.isEmpty else { continue }
                let local = try SyncLocalStore.rows(of: table, in: context)
                for key in known {
                    let id = String(key.dropFirst(prefix.count))
                    guard local[id] == nil else { continue }
                    isMissing = true
                    state.fingerprints[key] = nil
                    state.householdOf[key] = nil
                    state.forgetParents(of: table, id: id)
                }
            }
            if isMissing { state.restartCursors(of: group) }
        }
    }

    // MARK: Abmelden

    /// Abmelden mit „Behalten“: Alles bleibt und gehört weiter diesem Konto.
    /// Nur die Erledigungen gehen; ihr Zählerstand beginnt beim nächsten
    /// Anmelden wieder bei 0, dann kommen sie vollständig zurück.
    func signOutKeepingData(in context: ModelContext) throws {
        var state = store.load()
        try claim(&state, in: context)
        let local = try localKeys(in: context)
        try store.updateRowOwners { owners in
            owners.add(local.subtracting(state.ignored), to: user)
            // Liegt hier noch Fremdes von unbekannt, bleibt das nächste Konto vorsichtig.
            owners.isComplete = local.allSatisfy { owners.ids[$0] != nil }
        }
        state.completionCursors = [:]
        try store.save(state)
        try SyncLocalStore.removeCompletions(keeping: nil, in: context)
        try context.save()
    }

    /// Abmelden mit „Von diesem Gerät löschen“: Die Listen dieses Kontos gehen,
    /// Rezepte und Gewohnheiten nur, soweit der Server sie hat. Was ein anderes
    /// Konto hier behalten hat, bleibt. Liefert die Anzahl der entfernten
    /// Gewohnheiten. `habitsAreOnServer`: siehe `HabitServerData`.
    func signOutRemovingData(habitsAreOnServer: Bool, in context: ModelContext) throws -> Int {
        var state = store.load()
        try claim(&state, in: context)
        let synced = state.fingerprints
        let ownsHabits = usedHabitSync(state)
        state.habitsEnabled = habitsAreOnServer
        try SyncLocalStore.removeSyncedRecipes(known: state, in: context)
        let removedHabits = try SyncLocalStore.removeSyncedHabits(known: state, in: context)
        try SyncLocalStore.removeLists(except: state.ignored, in: context)

        // Was bleibt und auf dem Server liegt, kann kein anderes Konto hochladen.
        // Nie abgeglichene Rezepte sind frei, Gewohnheiten nur, wenn dieses
        // Konto hier nie welche abgeglichen hat.
        let left = try localKeys(in: context)
        let own = left.subtracting(state.ignored).filter { synced[$0] != nil || ownsHabits && SyncState.isHabit($0) }
        try store.updateRowOwners { $0.add(own, to: user) }
        let owners = store.rowOwners()
        try store.saveForeign(state.ignored.intersection(left).filter { owners.ids[$0] == nil })
        // Zuerst der Stand: Bricht es danach ab, sind die Zeilen noch da und
        // gelten beim nächsten Anmelden als neu, nicht als gelöscht.
        try store.remove()
        try context.save()
        try store.updateRowOwners { $0.remove { key, _ in !left.contains(key) } }
        return removedHabits
    }

    private func usedHabitSync(_ state: SyncState) -> Bool {
        let choice = HabitSyncConsent.choice(for: user, in: defaults)
        return choice.isOn || choice == .erasedElsewhere || !state.syncedHabitKeys.isEmpty
            || store.rowOwners().ids.contains { $0.value == me && SyncState.isHabit($0.key) }
    }

    /// Alles, was hier liegt. Haken fehlen, sie folgen ihrer Gewohnheit.
    private func localKeys(in context: ModelContext) throws -> Set<String> {
        var keys: Set<String> = []
        for table in SyncTable.allCases where table != .habitCompletions {
            keys.formUnion(try SyncLocalStore.rows(of: table, in: context).keys.map { SyncState.key(table, $0) })
        }
        return keys
    }

    // MARK: Konto gelöscht

    /// Eigenes gehört danach niemandem mehr, Fremdes bleibt auch für alle weiteren tabu.
    func accountDeleted(known state: SyncState) throws {
        let owners = store.rowOwners()
        try store.saveForeign(state.ignored.filter { owners.ids[$0] == nil })
        try store.updateRowOwners { $0.remove { _, owner in owner == me } }
        try store.remove()
    }
}
