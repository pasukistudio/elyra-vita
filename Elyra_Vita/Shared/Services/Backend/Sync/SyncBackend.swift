import Foundation
import Supabase

/// Was der Abgleich vom Server braucht. Ein Bereich ist die Konto-ID
/// (persönlich) oder später die Haushalt-ID.
protocol SyncBackend {
    /// Aktuelle Nummer des Änderungszählers.
    func sequence(of scope: UUID) async throws -> Int
    /// Zeilen mit `after < change_seq <= upTo`, auch gelöschte.
    func rows(_ table: SyncTable, scope: UUID, after: Int, upTo: Int) async throws -> [SyncRow]
    func upsert(_ rows: [SyncRow], into table: SyncTable) async throws
    /// `habitEpoch` nur bei Gewohnheiten: die Nummer, mit der dieses Gerät
    /// abgleicht. Beim Hochladen steht sie in den Zeilen (`sync_epoch`). Passt
    /// sie nicht mehr, wirft beides `SyncError.habitsErased`.
    func markDeleted(_ ids: [String], in table: SyncTable, habitEpoch: Int?) async throws
    /// Haushalte, in denen die angemeldete Person Mitglied ist.
    func households() async throws -> [UUID]
    /// Ob der Server die Haushaltspunkte kennt (neue Spalten und Erledigungen).
    /// Ohne Netz wirft die Abfrage; "nein" heißt: die Tabelle fehlt dort noch.
    func supportsHouseholdPoints() async throws -> Bool
    /// Ob der Server mehrere Wochentage je Aufgabe kennt (Spalte `weekdays`).
    /// Ohne Netz wirft die Abfrage; "nein" heißt: die Spalte fehlt dort noch.
    func supportsMultipleWeekdays() async throws -> Bool
    /// Ob der Server Aufgaben „x-mal pro Woche/Monat“ kennt (Spalte
    /// `times_per_period`). Ohne Netz wirft die Abfrage; "nein" heißt: die
    /// Spalte fehlt dort noch.
    func supportsTimesPerPeriod() async throws -> Bool
    /// Ob der Server das Auslassen einer Runde kennt (Spalte
    /// `task_completions.skipped`). Ohne Netz wirft die Abfrage; "nein" heißt:
    /// die Spalte fehlt dort noch.
    func supportsSkipping() async throws -> Bool
    /// Ob der Server Aufgaben „bei Bedarf“ kennt (Spalte
    /// `todo_tasks.cooldown_minutes`). Ohne Netz wirft die Abfrage; "nein"
    /// heißt: die Spalte fehlt dort noch.
    func supportsOnDemand() async throws -> Bool
    /// Ob der Server einmalige Aufgaben mit Punkten kennt (Spalte
    /// `todo_tasks.once`). Ohne Netz wirft die Abfrage; "nein" heißt: die
    /// Spalte fehlt dort noch.
    func supportsOnce() async throws -> Bool
    /// Ob der Server Symbol und Farbe einer Aufgabe kennt (Spalten
    /// `todo_tasks.symbol_name` und `color_name`). Ohne Netz wirft die Abfrage;
    /// "nein" heißt: die Spalten fehlen dort noch.
    func supportsTaskStyle() async throws -> Bool
    /// Ob der Server Rezepte und Rezeptbücher kennt (Tabelle `recipes`). Ohne
    /// Netz wirft die Abfrage; "nein" heißt: die Tabelle fehlt dort noch.
    func supportsRecipes() async throws -> Bool
    /// Ob der Server Gewohnheiten kennt und sie auch wieder löschen kann (Tabelle
    /// `habit_sync`). Ohne Netz wirft die Abfrage; "nein" heißt: die Tabelle
    /// fehlt dort noch.
    func supportsHabits() async throws -> Bool
    /// Stand der Zustimmung auf dem Server; nil, wenn dieses Konto dort noch nie
    /// Gewohnheiten abgeglichen hat.
    func habitSyncStatus() async throws -> HabitSyncStatus?
    /// Hält die Zustimmung fest und liefert die Nummer, die ab jetzt gilt.
    func enableHabitSync(version: Int) async throws -> Int
    /// Löscht alle Gewohnheiten und Haken des angemeldeten Kontos endgültig.
    func eraseHabits() async throws
    /// Ob zu diesem Konto noch Gewohnheiten oder eine Zustimmung auf dem Server liegen.
    func hasHabitsOnServer() async throws -> Bool
    /// Erledigungen eines Haushalts mit `after < change_seq <= upTo`, auch
    /// zurückgenommene. Sie haben keinen `owner_id` und brauchen deshalb eine
    /// eigene Abfrage.
    func completions(household: UUID, after: Int, upTo: Int) async throws -> [SyncRow]
}

extension SyncBackend {
    func households() async throws -> [UUID] { [] }
}

/// Der Abgleich gegen das Supabase-Projekt.
struct SupabaseSyncBackend: SyncBackend {
    private let client = BackendClient.shared
    private let pageSize = 500

    func sequence(of scope: UUID) async throws -> Int {
        // Die Funktion liefert nichts für Bereiche, die der Person nicht gehören.
        let value: Int? = try await client
            .rpc("scope_seq", params: ["scope": SyncFormat.key(scope)])
            .execute()
            .value
        return value ?? 0
    }

    func rows(_ table: SyncTable, scope: UUID, after: Int, upTo: Int) async throws -> [SyncRow] {
        // Ein Bereich ist das Konto (persönliche Zeilen) oder ein Haushalt.
        try await pages(
            of: table.rawValue,
            filter: "and(household_id.is.null,owner_id.eq.\(SyncFormat.key(scope))),household_id.eq.\(SyncFormat.key(scope))",
            after: after, upTo: upTo
        )
    }

    func completions(household: UUID, after: Int, upTo: Int) async throws -> [SyncRow] {
        try await pages(of: "task_completions", filter: "household_id.eq.\(SyncFormat.key(household))", after: after, upTo: upTo)
    }

    func supportsHouseholdPoints() async throws -> Bool {
        do {
            _ = try await client.from("task_completions").select("id").limit(1).execute()
            return true
        } catch {
            // PostgREST meldet eine fehlende Tabelle mit ihrem Namen ("Could not
            // find the table 'public.task_completions' …"). Alles andere, etwa
            // fehlendes Netz, bricht den Abgleich wie bisher ab.
            if error.localizedDescription.contains("task_completions") { return false }
            throw error
        }
    }

    func supportsMultipleWeekdays() async throws -> Bool {
        do {
            _ = try await client.from("todo_tasks").select("weekdays").limit(1).execute()
            return true
        } catch {
            // PostgREST meldet eine fehlende Spalte mit ihrem Namen ("column
            // todo_tasks.weekdays does not exist"). Alles andere bricht ab.
            if error.localizedDescription.contains("weekdays") { return false }
            throw error
        }
    }

    func supportsTimesPerPeriod() async throws -> Bool {
        do {
            _ = try await client.from("todo_tasks").select("times_per_period").limit(1).execute()
            return true
        } catch {
            // Wie bei `weekdays`: PostgREST nennt die fehlende Spalte beim Namen.
            if error.localizedDescription.contains("times_per_period") { return false }
            throw error
        }
    }

    func supportsSkipping() async throws -> Bool {
        do {
            _ = try await client.from("task_completions").select("skipped").limit(1).execute()
            return true
        } catch {
            // Wie bei `weekdays`: PostgREST nennt die fehlende Spalte beim Namen.
            if error.localizedDescription.contains("skipped") { return false }
            throw error
        }
    }

    func supportsOnDemand() async throws -> Bool {
        do {
            _ = try await client.from("todo_tasks").select("cooldown_minutes").limit(1).execute()
            return true
        } catch {
            // Wie bei `weekdays`: PostgREST nennt die fehlende Spalte beim Namen.
            if error.localizedDescription.contains("cooldown_minutes") { return false }
            throw error
        }
    }

    func supportsOnce() async throws -> Bool {
        do {
            _ = try await client.from("todo_tasks").select("once").limit(1).execute()
            return true
        } catch {
            // Wie bei `weekdays`: PostgREST nennt die fehlende Spalte beim Namen.
            // „once“ steckt auch in anderen Wörtern, daher mit „column“.
            let message = error.localizedDescription
            if message.contains("once"), message.contains("column") { return false }
            throw error
        }
    }

    func supportsTaskStyle() async throws -> Bool {
        do {
            _ = try await client.from("todo_tasks").select("symbol_name,color_name").limit(1).execute()
            return true
        } catch {
            // Wie bei `weekdays`: PostgREST nennt die fehlende Spalte beim Namen.
            let message = error.localizedDescription
            if message.contains("symbol_name") || message.contains("color_name") { return false }
            throw error
        }
    }

    func supportsRecipes() async throws -> Bool {
        do {
            _ = try await client.from("recipes").select("id").limit(1).execute()
            return true
        } catch {
            // Wie bei `task_completions`: PostgREST nennt die fehlende Tabelle
            // beim Namen ("Could not find the table 'public.recipes' …").
            if error.localizedDescription.contains("recipes") { return false }
            throw error
        }
    }

    func supportsHabits() async throws -> Bool {
        do {
            _ = try await client.from("habit_sync").select("epoch").limit(1).execute()
            return true
        } catch {
            // Wie bei `recipes`: PostgREST nennt die fehlende Tabelle beim Namen.
            if error.localizedDescription.contains("habit_sync") { return false }
            throw error
        }
    }

    func habitSyncStatus() async throws -> HabitSyncStatus? {
        let rows: [SyncRow] = try await client.from("habit_sync")
            .select("epoch,consented_at").limit(1).execute().value
        guard let row = rows.first, let epoch = row.int("epoch") else { return nil }
        return HabitSyncStatus(epoch: epoch, hasConsent: row.string("consented_at") != nil)
    }

    func enableHabitSync(version: Int) async throws -> Int {
        try await client.rpc("enable_habit_sync", params: ["version": version]).execute().value
    }

    func eraseHabits() async throws {
        try await client.rpc("erase_habits").execute()
    }

    func hasHabitsOnServer() async throws -> Bool {
        if try await habitSyncStatus()?.hasConsent == true { return true }
        // Auch gelöscht Markiertes zählt. Haken gibt es nie ohne ihre Gewohnheit.
        let rows: [SyncRow] = try await client.from("habits").select("id").limit(1).execute().value
        return !rows.isEmpty
    }

    /// Meldet der Server eine veraltete Nummer, gilt die Zustimmung nicht mehr
    /// (`private.check_habit_epoch`).
    private func checkingHabitEpoch(_ request: () async throws -> Void) async throws {
        do {
            try await request()
        } catch {
            throw Self.translated(error)
        }
    }

    static func translated(_ error: Error) -> Error {
        (error as? PostgrestError)?.code == "VH001" ? SyncError.habitsErased : error
    }

    /// Lädt seitenweise alle Zeilen, die `filter` (PostgREST "or") erfüllen.
    private func pages(of table: String, filter: String, after: Int, upTo: Int) async throws -> [SyncRow] {
        var result: [SyncRow] = []
        var cursor = after
        while true {
            let page: [SyncRow] = try await client.from(table)
                .select()
                .or(filter)
                .gt("change_seq", value: cursor)
                .lte("change_seq", value: upTo)
                .order("change_seq")
                .limit(pageSize)
                .execute()
                .value
            result += page
            guard page.count == pageSize, let last = page.last?.int("change_seq") else { return result }
            cursor = last
        }
    }

    func households() async throws -> [UUID] {
        struct Membership: Decodable { let household_id: UUID }
        let memberships: [Membership] = try await client.from("household_members")
            .select("household_id")
            .execute()
            .value
        // Die Regel zeigt auch die anderen Mitglieder: jeder Haushalt nur einmal.
        return Array(Set(memberships.map(\.household_id)))
    }

    func upsert(_ rows: [SyncRow], into table: SyncTable) async throws {
        try await checkingHabitEpoch {
            try await client.from(table.rawValue)
                .upsert(rows, returning: .minimal)
                .execute()
        }
    }

    func markDeleted(_ ids: [String], in table: SyncTable, habitEpoch: Int?) async throws {
        var change: SyncRow = ["deleted_at": SyncFormat.timestamp(.now)]
        if let habitEpoch { change["sync_epoch"] = .int(habitEpoch) }
        // Die IDs stehen in der Adresse, deshalb in Portionen.
        for start in stride(from: 0, to: ids.count, by: 100) {
            let portion = Array(ids[start ..< min(start + 100, ids.count)])
            try await checkingHabitEpoch {
                try await client.from(table.rawValue)
                    .update(change, returning: .minimal)
                    .in("id", values: portion)
                    .execute()
            }
        }
    }
}
