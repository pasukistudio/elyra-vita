import Foundation
import SwiftData

/// Was der Server über den Abgleich der Gewohnheiten weiß (`habit_sync`).
struct HabitSyncStatus: Equatable {
    /// Steigt mit jedem Löschen der Gewohnheiten vom Server.
    var epoch: Int
    /// Ob seit dem letzten Löschen jemand (wieder) eingeschaltet hat.
    var hasConsent: Bool
}

/// Einschalten, Löschen vom Server und die Frage, ob beim Abmelden Gewohnheiten
/// von diesem Gerät dürfen (#27). Ohne Oberfläche, damit es sich prüfen lässt.
@MainActor
struct HabitServerData {
    let backend: SyncBackend
    let store: SyncStateStore
    let user: UUID
    var defaults: UserDefaults = .standard

    /// Schaltet ein. Es gilt erst, wenn der Server geantwortet hat; bis dahin
    /// und bei einem Fehler bleibt es hier aus.
    func enable() async throws {
        HabitSyncConsent.set(.off, for: user, in: defaults)
        let epoch = try await backend.enableHabitSync(version: HabitSyncConsent.version)
        HabitSyncConsent.set(.on(epoch: epoch), for: user, in: defaults)
    }

    /// Löscht alle Gewohnheiten und Haken dieses Kontos vom Server. Hier bleibt
    /// alles. Der Abgleich ist danach auf jeden Fall aus, auch nach einem
    /// Fehler: Dann ist offen, ob der Server gelöscht hat. Nur ohne laufenden
    /// Abgleich aufrufen.
    func erase() async throws {
        HabitSyncConsent.set(.off, for: user, in: defaults)
        do {
            try await backend.eraseHabits()
        } catch {
            // Die Antwort kann verloren gehen, obwohl gelöscht wurde.
            guard try await !backend.hasHabitsOnServer() else { throw error }
        }
        var state = store.load()
        try store.updateHabitOwners { $0.add(state.syncedHabitIDs, to: user) }
        state.forgetHabits()
        try store.save(state)
    }

    /// Ob hier alles geladen ist, was der Server unter dieser Nummer hat. Ein
    /// geglückter Abgleich allein sagt das nicht: Gilt die Zustimmung nicht
    /// mehr, lässt er die Gewohnheiten aus.
    func hasSynced(epoch: Int) -> Bool {
        let state = store.load()
        return HabitSyncConsent.epoch(for: user, in: defaults) == epoch
            && state.isSynced(.habits) && state.habitsEpoch == epoch && state.habitsMerged
    }

    /// Vor dem Abmelden: Was danach noch hier liegt, gehört weiter diesem Konto.
    /// Hat es hier nie Gewohnheiten abgeglichen und bleiben die Daten nicht
    /// ausdrücklich seine (`keepingLocalData`), sind sie wie bisher frei.
    func rememberOwner(known state: SyncState, keepingLocalData: Bool, in context: ModelContext) throws {
        let choice = HabitSyncConsent.choice(for: user, in: defaults)
        let owners = store.habitOwners()
        let me = SyncFormat.key(user)
        let usedSync = choice.isOn || choice == .erasedElsewhere || !state.syncedHabitIDs.isEmpty
            || owners.ids.values.contains(me)
        // Lief hier für dieses Konto noch kein Abgleich, steht nur nach einem
        // vollständigen Abmelden fest, was dem vorigen gehört.
        let owner = store.owner()
        let canTell = owner == nil || owner == me || owners.isComplete
        let local = try SyncLocalStore.rows(of: .habits, in: context).keys
        var ids = state.syncedHabitIDs
        if canTell, keepingLocalData || usedSync {
            ids.formUnion(local.filter { !state.ignored.contains(SyncState.key(.habits, $0)) })
        }
        try store.updateHabitOwners { owners in
            owners.add(ids, to: user)
            // Liegt hier noch Fremdes von unbekannt, bleibt das nächste Konto vorsichtig.
            owners.isComplete = canTell && keepingLocalData && local.allSatisfy { owners.ids[$0] != nil }
        }
    }

    /// Ob der Server die Gewohnheiten noch so hat, wie dieses Gerät glaubt. Nur
    /// dann dürfen sie beim Abmelden von hier verschwinden; ohne Netz oder nach
    /// dem Löschen auf einem anderen Gerät wäre es womöglich die letzte Kopie.
    func serverStillHasHabits(known state: SyncState) async -> Bool {
        guard let epoch = HabitSyncConsent.epoch(for: user, in: defaults), state.habitsEpoch == epoch,
              let status = try? await backend.habitSyncStatus() else { return false }
        return status == HabitSyncStatus(epoch: epoch, hasConsent: true)
    }
}
