#if DEBUG
import CryptoKit
import SwiftData
import XCTest
@testable import Elyra_Vita

// MARK: - Nachgebildeter Server

/// Verhält sich wie die Datenbank: Zähler je Bereich, jede Zeile gehört einem
/// Konto, fremde Zeilen sind unsichtbar und nicht zu ändern, Löschmarkierung
/// bleibt, ganze Zeile pro Hochladen.
@MainActor
final class FakeSyncBackend {
    struct Offline: Error {}
    struct Forbidden: Error {}

    var counters: [UUID: Int] = [:]
    var tables: [SyncTable: [String: SyncRow]] = [:]
    var owners: [String: UUID] = [:]
    /// Kennt der Server die Haushaltspunkte (Migration eingespielt)?
    var supportsPoints = true
    /// Kennt der Server mehrere Wochentage (Spalte `weekdays`)? Beim Einschalten
    /// bekommen vorhandene Aufgaben ihren Wochentag als Auswahl, ohne neue
    /// Abgleichnummer, wie in der Migration.
    var supportsWeekdays = true {
        didSet {
            guard supportsWeekdays, !oldValue else { return }
            for (id, var row) in tables[.todoTasks] ?? [:] where row["weekdays"] == nil {
                row["weekdays"] = row.int("weekday").map { .int(WeekdayMask.bit($0)) } ?? .null
                tables[.todoTasks]?[id] = row
            }
        }
    }
    /// Kennt der Server „x-mal pro Woche/Monat“ (Spalte `times_per_period`)?
    /// Nur zusammen mit mehreren Wochentagen, wie die Migrationen der Reihe nach.
    var supportsTimes = true
    var timesAvailable: Bool { supportsPoints && supportsWeekdays && supportsTimes }
    /// Kennt der Server das Auslassen (`skip_task`, Spalte `skipped`)? Nur nach der Anzahl.
    var supportsSkip = true
    /// Kennt der Server „bei Bedarf“ (Spalte `cooldown_minutes`)? Nur nach der Anzahl.
    var supportsOnDemand = true
    var onDemandAvailable: Bool { timesAvailable && supportsOnDemand }
    /// Kennt der Server „einmalig“ (Spalte `once`)? Nur nach „bei Bedarf“.
    var supportsOnce = true
    var onceAvailable: Bool { onDemandAvailable && supportsOnce }
    /// Kennt der Server Symbol und Farbe einer Aufgabe? Nur nach „einmalig“.
    var supportsStyle = true
    var styleAvailable: Bool { onceAvailable && supportsStyle }
    static let styleDefaults: SyncRow = ["symbol_name": .string(""), "color_name": .string("")]
    /// Kennt der Server Rezepte und Rezeptbücher (eigene Migration)?
    var supportsRecipes = true
    /// Kennt der Server Gewohnheiten (eigene Migration)?
    var supportsHabits = true
    /// Welche Tabellen in welchem Bereich geladen wurden.
    private(set) var rowRequests: [(table: SyncTable, scope: UUID)] = []
    /// `habit_sync` je Konto: Nummer und ob zugestimmt ist (`20261230100000_erase_habits.sql`).
    var habitSync: [UUID: HabitSyncStatus] = [:]
    /// Läuft einmal unmittelbar vor dem nächsten Hochladen von Gewohnheiten.
    var beforeHabitUpsertOnce: (() -> Void)?
    /// Läuft einmal unmittelbar vor dem nächsten Hochladen, egal wovon.
    var beforeUpsertOnce: (() -> Void)?
    /// Das nächste Löschen der Gewohnheiten kommt an, nur die Antwort geht verloren.
    var loseEraseAnswerOnce = false
    /// Fragen und Aufträge zu `habit_sync` scheitern.
    var habitSyncOffline = false
    /// Wie oft nach den Gewohnheiten gefragt wurde.
    private(set) var habitProbes = 0
    /// `task_completions` nach ID.
    var completionRows: [String: SyncRow] = [:]
    struct UnknownColumn: Error {}
    /// Standardwerte der neuen Spalten, wie die Datenbank sie füllt.
    static let pointsDefaults: [SyncTable: SyncRow] = [
        .todoLists: ["counts_points": .bool(false)],
        .todoTasks: ["recurrence": .string("none"), "interval_days": .int(1), "weekday": .null, "points": .int(1),
                     "next_due": .null, "reminder_minutes": .null],
    ]
    var failAfterUpserts: Int?
    /// Das Herunterladen dieser Tabelle bricht einmal ab.
    var failRowsOnce: SyncTable?
    /// Das nächste Löschen kommt an, nur die Antwort geht verloren.
    var loseDeleteAnswerOnce = false
    private(set) var upsertedRows = 0
    private(set) var deleteCalls = 0

    /// Die Sicht eines angemeldeten Kontos auf den Server.
    func backend(for user: UUID) -> SyncBackend {
        Access(server: self, user: user)
    }

    func liveIDs(_ table: SyncTable, owner: UUID? = nil) -> Set<String> {
        Set((tables[table] ?? [:]).filter { id, row in
            !row.isDeleted && (owner == nil || owners["\(table.rawValue)/\(id)"] == owner)
        }.keys)
    }

    // MARK: Gewohnheiten vom Server löschen

    /// Wie `enable_habit_sync`.
    @discardableResult
    func enableHabits(_ user: UUID) -> Int {
        habitSync[user, default: HabitSyncStatus(epoch: 1, hasConsent: true)].hasConsent = true
        return habitSync[user]?.epoch ?? 1
    }

    /// Wie `erase_habits`: hart, ohne Löschmarken, der Zähler bleibt.
    func eraseHabits(_ user: UUID) {
        guard habitSync[user]?.hasConsent == true || hasHabitRows(user) else { return }
        habitSync[user] = HabitSyncStatus(epoch: (habitSync[user]?.epoch ?? 1) + 1, hasConsent: false)
        for table in SyncTableGroup.habits.tables {
            for id in (tables[table] ?? [:]).keys where owners["\(table.rawValue)/\(id)"] == user {
                tables[table]?[id] = nil
                owners["\(table.rawValue)/\(id)"] = nil
            }
        }
    }

    func hasHabitRows(_ user: UUID) -> Bool {
        SyncTableGroup.habits.tables.contains { table in
            (tables[table] ?? [:]).keys.contains { owners["\(table.rawValue)/\($0)"] == user }
        }
    }

    // MARK: Haushalte

    private var members: [UUID: Set<UUID>] = [:]

    func addMember(_ user: UUID, to household: UUID) {
        members[household, default: []].insert(user)
    }

    func removeMember(_ user: UUID, from household: UUID) {
        members[household]?.remove(user)
    }

    /// Bereich einer Serverzeile: Haushalt oder Besitzer.
    private func scope(of row: SyncRow, owner: UUID) -> UUID {
        row.uuid("household_id") ?? owner
    }

    private func canSee(_ scope: UUID, user: UUID) -> Bool {
        scope == user || members[scope]?.contains(user) == true
    }

    /// Wie `share_list`: Kopie mit neuen IDs im Haushalt, das Persönliche gilt als gelöscht.
    func shareShoppingList(_ listID: UUID, owner: UUID, into household: UUID) {
        let listKey = SyncFormat.key(listID)
        guard var list = tables[.shoppingLists]?[listKey] else { return }
        let newList = UUID()
        func store(_ table: SyncTable, _ row: SyncRow, id: UUID, creator: UUID) {
            var copy = row
            copy["id"] = SyncFormat.value(id)
            copy["household_id"] = SyncFormat.value(household)
            copy["deleted_at"] = .null
            counters[household, default: 0] += 1
            copy["change_seq"] = .int(counters[household, default: 0])
            copy["updated_at"] = SyncFormat.timestamp(.now)
            tables[table, default: [:]][SyncFormat.key(id)] = copy
            owners["\(table.rawValue)/\(SyncFormat.key(id))"] = creator
        }
        store(.shoppingLists, list, id: newList, creator: owner)
        for (id, row) in tables[.shoppingItems] ?? [:] where row.uuid("list_id") == listID && !row.isDeleted {
            var child = row
            child["list_id"] = SyncFormat.value(newList)
            store(.shoppingItems, child, id: UUID(), creator: owner)
            _ = id
        }
        // Persönliche Zeilen als gelöscht markieren.
        for table in [SyncTable.shoppingItems, .shoppingLists] {
            for (id, var row) in tables[table] ?? [:] where
                (table == .shoppingLists ? id == listKey : row.uuid("list_id") == listID) && row.uuid("household_id") == nil {
                counters[owner, default: 0] += 1
                row["deleted_at"] = SyncFormat.timestamp(.now)
                row["change_seq"] = .int(counters[owner, default: 0])
                tables[table]?[id] = row
            }
        }
        list["deleted_at"] = tables[.shoppingLists]?[listKey]?["deleted_at"] ?? .null
    }

    func householdLiveIDs(_ table: SyncTable, household: UUID) -> Set<String> {
        Set((tables[table] ?? [:]).filter { _, row in
            !row.isDeleted && row.uuid("household_id") == household
        }.keys)
    }

    func isMember(_ user: UUID, of household: UUID) -> Bool {
        members[household]?.contains(user) == true
    }

    /// Zählt im Bereich weiter und liefert die neue Nummer.
    func nextSeq(_ scope: UUID) -> Int {
        counters[scope, default: 0] += 1
        return counters[scope, default: 0]
    }

    fileprivate struct Access: SyncBackend {
        let server: FakeSyncBackend
        let user: UUID

        func households() async throws -> [UUID] {
            server.members.filter { $0.value.contains(user) }.map(\.key)
        }

        func supportsHouseholdPoints() async throws -> Bool {
            server.supportsPoints
        }

        func supportsMultipleWeekdays() async throws -> Bool {
            server.supportsPoints && server.supportsWeekdays
        }

        func supportsTimesPerPeriod() async throws -> Bool {
            server.timesAvailable
        }

        func supportsSkipping() async throws -> Bool {
            server.timesAvailable && server.supportsSkip
        }

        func supportsOnDemand() async throws -> Bool {
            server.onDemandAvailable
        }

        func supportsOnce() async throws -> Bool {
            server.onceAvailable
        }

        func supportsTaskStyle() async throws -> Bool {
            server.styleAvailable
        }

        func supportsRecipes() async throws -> Bool {
            server.supportsRecipes
        }

        func supportsHabits() async throws -> Bool {
            server.habitProbes += 1
            return server.supportsHabits
        }

        func habitSyncStatus() async throws -> HabitSyncStatus? {
            guard server.supportsHabits else { throw UnknownColumn() }
            if server.habitSyncOffline { throw Offline() }
            return server.habitSync[user]
        }

        func enableHabitSync(version: Int) async throws -> Int {
            guard server.supportsHabits else { throw UnknownColumn() }
            if server.habitSyncOffline { throw Offline() }
            return server.enableHabits(user)
        }

        func eraseHabits() async throws {
            if server.habitSyncOffline { throw Offline() }
            server.eraseHabits(user)
            if server.loseEraseAnswerOnce {
                server.loseEraseAnswerOnce = false
                throw Offline()
            }
        }

        func hasHabitsOnServer() async throws -> Bool {
            if server.habitSyncOffline { throw Offline() }
            return server.habitSync[user]?.hasConsent == true || server.hasHabitRows(user)
        }

        /// Wie `private.check_habit_epoch`: Jede Änderung nennt die passende Nummer.
        private func checkHabitEpoch(_ epoch: Int?) throws {
            guard let status = server.habitSync[user], status.hasConsent, status.epoch == epoch
            else { throw SyncError.habitsErased }
        }

        /// Wie die Prüfregeln und Auslöser in `20261226100000_habits.sql`.
        private func checkHabitRow(_ row: SyncRow, id: String, table: SyncTable) throws {
            guard row["household_id"] == nil || row["household_id"] == .null else { throw Forbidden() }
            if table == .habits {
                let target = row.double("auto_target") ?? 0
                let valid = switch row.string("auto_metric") {
                case "": target == 0
                case "steps": target == 0 || (500 ... 50000).contains(target)
                case "activeEnergy": target == 0 || (50 ... 5000).contains(target)
                case "workoutMinutes": target == 0 || (5 ... 600).contains(target)
                case "sleepHours": target == 0 || (1 ... 14).contains(target)
                default: false
                }
                guard valid, (row.string("name") ?? "").unicodeScalars.count <= 200 else { throw Forbidden() }
            } else {
                guard let habit = row.string("habit_id"), let day = row.string("day") else { throw Forbidden() }
                let digest = SHA256.hash(data: Data("\(habit)/\(day)".utf8)).prefix(16)
                let hex = digest.map { String(format: "%02x", $0) }.joined()
                let latest = PlainDay.string(from: Date.now.addingTimeInterval(86400), calendar: PlainDay.utc)
                guard id.replacingOccurrences(of: "-", with: "") == hex, day >= "2000-01-01", day <= latest
                else { throw Forbidden() }
            }
        }

        func completions(household: UUID, after: Int, upTo: Int) async throws -> [SyncRow] {
            guard server.supportsPoints else { throw UnknownColumn() }
            guard server.canSee(household, user: user) else { return [] }
            return server.completionRows.values
                .filter { $0.uuid("household_id") == household }
                .filter { ($0.int("change_seq") ?? 0) > after && ($0.int("change_seq") ?? 0) <= upTo }
                .sorted { ($0.int("change_seq") ?? 0) < ($1.int("change_seq") ?? 0) }
        }

        func sequence(of scope: UUID) async throws -> Int {
            // Wie `scope_seq`: für fremde Bereiche kommt nichts.
            server.canSee(scope, user: user) ? server.counters[scope, default: 0] : 0
        }

        func rows(_ table: SyncTable, scope: UUID, after: Int, upTo: Int) async throws -> [SyncRow] {
            // Ohne Migration gibt es die Rezept-Tabellen nicht.
            if table.group == .recipes, !server.supportsRecipes { throw UnknownColumn() }
            if table.group == .habits, !server.supportsHabits { throw UnknownColumn() }
            server.rowRequests.append((table, scope))
            if server.failRowsOnce == table {
                server.failRowsOnce = nil
                throw Offline()
            }
            guard server.canSee(scope, user: user) else { return [] }
            return (server.tables[table] ?? [:]).filter { id, row in
                guard let owner = server.owners["\(table.rawValue)/\(id)"] else { return false }
                return server.scope(of: row, owner: owner) == scope
            }
            .values
            .filter { ($0.int("change_seq") ?? 0) > after && ($0.int("change_seq") ?? 0) <= upTo }
            .sorted { ($0.int("change_seq") ?? 0) < ($1.int("change_seq") ?? 0) }
            .map { row in
                // Wie PostgREST: als JSON übertragen (jsonb mit eigener Schlüsselreihenfolge).
                if table.group == .recipes || table.group == .habits {
                    return (try? JSONDecoder().decode(SyncRow.self, from: JSONEncoder().encode(row))) ?? row
                }
                // Ohne Migration gibt es die Spalten nicht, mit ihr haben sie Standardwerte.
                guard let defaults = FakeSyncBackend.pointsDefaults[table] else { return row }
                guard server.supportsPoints else {
                    return row.filter {
                        defaults[$0.key] == nil
                            && !["weekdays", "times_per_period", "cooldown_minutes", "once", "symbol_name", "color_name"].contains($0.key)
                    }
                }
                var merged = row.merging(defaults) { stored, _ in stored }
                guard table == .todoTasks else { return merged }
                if server.supportsWeekdays {
                    merged = merged.merging(["weekdays": .null]) { stored, _ in stored }
                } else {
                    merged = merged.filter { $0.key != "weekdays" }
                }
                if server.timesAvailable {
                    merged = merged.merging(["times_per_period": .null]) { stored, _ in stored }
                } else {
                    merged = merged.filter { $0.key != "times_per_period" }
                }
                if server.onDemandAvailable {
                    merged = merged.merging(["cooldown_minutes": .null]) { stored, _ in stored }
                } else {
                    merged = merged.filter { $0.key != "cooldown_minutes" }
                }
                if server.onceAvailable {
                    merged = merged.merging(["once": .null]) { stored, _ in stored }
                } else {
                    merged = merged.filter { $0.key != "once" }
                }
                if server.styleAvailable { return merged.merging(FakeSyncBackend.styleDefaults) { stored, _ in stored } }
                return merged.filter { FakeSyncBackend.styleDefaults[$0.key] == nil }
            }
        }

        func upsert(_ rows: [SyncRow], into table: SyncTable) async throws {
            server.beforeUpsertOnce?()
            server.beforeUpsertOnce = nil
            if table.group == .recipes, !server.supportsRecipes { throw UnknownColumn() }
            if table.group == .habits {
                guard server.supportsHabits else { throw UnknownColumn() }
                server.beforeHabitUpsertOnce?()
                server.beforeHabitUpsertOnce = nil
                for row in rows { try checkHabitEpoch(row.int("sync_epoch")) }
                // Eine Spalte nur in einzelnen Zeilen würde in den anderen zu null.
                guard Set(rows.map { Set($0.keys) }).count <= 1 else { throw UnknownColumn() }
            }
            for row in rows {
                if let limit = server.failAfterUpserts, server.upsertedRows >= limit { throw Offline() }
                guard let id = row.string("id") else { continue }
                let key = "\(table.rawValue)/\(id)"
                let household = row.uuid("household_id")
                let scope = household ?? user
                if let household {
                    // Zugriffsregel: nur Mitglieder schreiben im Haushalt.
                    guard server.members[household]?.contains(user) == true else { throw Forbidden() }
                } else if let owner = server.owners[key], owner != user {
                    // Persönlich: fremde Zeilen sind tabu.
                    throw Forbidden()
                }
                // Ein Eintrag braucht seine Eltern im selben Bereich.
                for parent in table.parents {
                    guard let parentID = row.string(parent.column) else { continue }
                    guard let parentRow = server.tables[parent.table]?[parentID],
                          let parentOwner = server.owners["\(parent.table.rawValue)/\(parentID)"],
                          server.scope(of: parentRow, owner: parentOwner) == scope || parentRow.isEmpty
                    else { throw Forbidden() }
                }
                if !server.supportsPoints, let defaults = FakeSyncBackend.pointsDefaults[table],
                   row.keys.contains(where: { defaults[$0] != nil }) {
                    // PostgREST: "Could not find the 'recurrence' column".
                    throw UnknownColumn()
                }
                if table == .todoTasks, row["weekdays"] != nil, !(server.supportsPoints && server.supportsWeekdays) {
                    // PostgREST: "Could not find the 'weekdays' column".
                    throw UnknownColumn()
                }
                if table == .todoTasks, row["times_per_period"] != nil, !server.timesAvailable {
                    // PostgREST: "Could not find the 'times_per_period' column".
                    throw UnknownColumn()
                }
                if table == .todoTasks, row["cooldown_minutes"] != nil, !server.onDemandAvailable {
                    // PostgREST: "Could not find the 'cooldown_minutes' column".
                    throw UnknownColumn()
                }
                if table == .todoTasks, row["once"] != nil, !server.onceAvailable {
                    // PostgREST: "Could not find the 'once' column".
                    throw UnknownColumn()
                }
                if table == .todoTasks, row["symbol_name"] != nil || row["color_name"] != nil, !server.styleAvailable {
                    // PostgREST: "Could not find the 'symbol_name' column".
                    throw UnknownColumn()
                }
                var stored = server.tables[table]?[id] ?? [:]
                let before = stored
                for (field, value) in row {
                    stored[field] = value
                }
                // Wie der Trigger `align_weekdays`: Wochentag und Auswahl passen zusammen.
                if table == .todoTasks, server.supportsPoints, server.supportsWeekdays {
                    let weekdayBit: SyncValue = stored.int("weekday").map { .int(WeekdayMask.bit($0)) } ?? .null
                    if !before.isEmpty, stored["weekdays"] == before["weekdays"], stored["weekday"] != before["weekday"] {
                        stored["weekdays"] = weekdayBit
                    } else if let mask = stored.int("weekdays"), WeekdayMask.isValid(mask) {
                        stored["weekday"] = WeekdayMask.first(mask).map(SyncValue.int) ?? .null
                    } else if stored["weekdays"] == nil || stored["weekdays"] == .null {
                        stored["weekdays"] = weekdayBit
                    }
                }
                // Wie der Trigger `keep_count_plan`: Eine App, die die Anzahl nicht
                // kennt, ändert den Plan einer solchen Aufgabe nicht.
                let countKinds = ["per_week", "per_month"]
                if table == .todoTasks, let old = before.string("recurrence"), countKinds.contains(old),
                   !countKinds.contains(stored.string("recurrence") ?? ""),
                   stored["times_per_period"] == before["times_per_period"] {
                    for field in ["recurrence", "interval_days", "weekday", "weekdays", "next_due", "reminder_minutes",
                                  "due_date", "is_completed", "completed_at"] {
                        stored[field] = before[field]
                    }
                }
                // Wie der Trigger `keep_on_demand_plan`: Eine App, die „bei Bedarf“
                // nicht kennt, ändert den Plan einer solchen Aufgabe nicht.
                if table == .todoTasks, before.string("recurrence") == "on_demand",
                   stored.string("recurrence") != "on_demand", stored["cooldown_minutes"] == before["cooldown_minutes"] {
                    for field in ["recurrence", "interval_days", "weekday", "weekdays", "times_per_period", "next_due",
                                  "reminder_minutes", "due_date", "is_completed", "completed_at"] {
                        stored[field] = before[field]
                    }
                }
                // Wie der Trigger `keep_once_plan`: Eine App, die „einmalig“ nicht
                // kennt, ändert den Plan nicht; erledigt setzt nur der Server.
                if table == .todoTasks, before.string("recurrence") == "once" {
                    if stored.string("recurrence") != "once", stored["once"] == before["once"] {
                        for field in ["recurrence", "interval_days", "weekday", "weekdays", "times_per_period",
                                      "cooldown_minutes", "next_due", "reminder_minutes", "is_completed",
                                      "completed_at"] {
                            stored[field] = before[field]
                        }
                    }
                    let lists = [before.string("list_id"), stored.string("list_id")].compactMap { $0 }
                    if stored.string("recurrence") == "once",
                       lists.contains(where: { server.tables[.todoLists]?[$0]?.bool("counts_points") == true }) {
                        stored["is_completed"] = before["is_completed"]
                        stored["completed_at"] = before["completed_at"]
                    }
                }
                // Wie der Trigger `keep_next_due`: ohne Planänderung bleibt die Fälligkeit.
                if table == .todoTasks, let old = before.string("recurrence"), old != "none",
                   stored["recurrence"] == before["recurrence"], stored["interval_days"] == before["interval_days"],
                   stored["weekday"] == before["weekday"], stored["weekdays"] == before["weekdays"],
                   stored["times_per_period"] == before["times_per_period"] {
                    stored["next_due"] = before["next_due"]
                }
                // Wie `within_limit`: Neue Zeilen nur unter der Grenze des Bereichs.
                if before.isEmpty, let limit = table.rowLimit {
                    let live = (server.tables[table] ?? [:]).filter { key, existing in
                        guard let owner = server.owners["\(table.rawValue)/\(key)"] else { return false }
                        return !existing.isDeleted && server.scope(of: existing, owner: owner) == scope
                    }.count
                    if live >= limit { throw Forbidden() }
                }
                if table.group == .habits { try checkHabitRow(row, id: id, table: table) }
                // Wie die feste ID in der Datenbank.
                if table == .recipeBookEntries {
                    guard let book = row.uuid("book_id"), let recipe = row.uuid("recipe_id"),
                          SyncFormat.key(SyncLocalStore.entryID(book: book, recipe: recipe)) == id else { throw Forbidden() }
                }
                // Gelöscht bleibt gelöscht, außer eine Tabelle erlaubt das
                // Wiederanlegen und das Gerät schickt die Zeile ausdrücklich ohne
                // Markierung (`stamp_change('revivable')`).
                if case .string = before["deleted_at"], !((table.isRevivable || table == .habits) && row["deleted_at"] == .null) {
                    stored["deleted_at"] = before["deleted_at"]
                } else if case .string = stored["deleted_at"] {} else { stored["deleted_at"] = .null }
                server.counters[scope, default: 0] += 1
                stored["change_seq"] = .int(server.counters[scope, default: 0])
                stored["updated_at"] = SyncFormat.timestamp(.now)
                server.tables[table, default: [:]][id] = stored
                if server.owners[key] == nil { server.owners[key] = user }
                server.upsertedRows += 1
            }
        }

        func markDeleted(_ ids: [String], in table: SyncTable, habitEpoch: Int?) async throws {
            // Wie der Auslöser je Zeile: Wo nichts mehr liegt, prüft er nichts.
            if table.group == .habits, ids.contains(where: {
                server.tables[table]?[$0] != nil && server.owners["\(table.rawValue)/\($0)"] == user
            }) { try checkHabitEpoch(habitEpoch) }
            server.deleteCalls += 1
            for id in ids {
                // Fremde Zeilen sieht das Konto nicht, das Löschen trifft nichts.
                guard let owner = server.owners["\(table.rawValue)/\(id)"], var stored = server.tables[table]?[id] else { continue }
                let scope = server.scope(of: stored, owner: owner)
                guard server.canSee(scope, user: user) else { continue }
                server.counters[scope, default: 0] += 1
                stored["deleted_at"] = SyncFormat.timestamp(.now)
                stored["change_seq"] = .int(server.counters[scope, default: 0])
                server.tables[table]?[id] = stored
            }
            if server.loseDeleteAnswerOnce {
                server.loseDeleteAnswerOnce = false
                throw Offline()
            }
        }
    }
}

// MARK: - Gerät

@MainActor
final class Device {
    let container: ModelContainer
    let context: ModelContext
    let server: FakeSyncBackend
    let stateDirectory: URL
    let deletionLimit: Int
    private(set) var user: UUID
    private(set) var engine: SyncEngine
    /// Zustimmung zum Abgleich der Gewohnheiten (`HabitSyncConsent`).
    var syncsHabits = false
    /// Ob die App ihn überhaupt anbietet.
    var offersHabits = true
    /// Eigene `UserDefaults` je Gerät (alte IDs zusammengelegter Gewohnheiten).
    let defaults: UserDefaults
    private let defaultsName = "Device.\(UUID().uuidString)"
    /// Wie oft geänderte Gewohnheiten gemeldet wurden (Erinnerungen neu planen).
    private(set) var habitChangeCalls = 0

    init(backend: FakeSyncBackend, user: UUID, deletionLimit: Int = 20) throws {
        container = try TestStore.inMemory()
        context = ModelContext(container)
        stateDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defaults = UserDefaults(suiteName: defaultsName) ?? .standard
        server = backend
        self.user = user
        self.deletionLimit = deletionLimit
        engine = SyncEngine(
            backend: backend.backend(for: user), store: SyncStateStore(user: user, directory: stateDirectory),
            deletionLimit: deletionLimit
        )
    }

    deinit {
        try? FileManager.default.removeItem(at: stateDirectory)
        UserDefaults.standard.removePersistentDomain(forName: defaultsName)
    }

    /// Melden ein anderes Konto an, die lokalen Daten bleiben liegen.
    func signIn(as newUser: UUID) {
        user = newUser
        engine = SyncEngine(
            backend: server.backend(for: newUser), store: SyncStateStore(user: newUser, directory: stateDirectory),
            deletionLimit: deletionLimit
        )
    }

    /// Abmelden wie `SyncCoordinator.prepareSignOut`.
    func signOut(keepingData: Bool, habitsAreOnServer: Bool = true) throws {
        let ownership = SyncOwnership(store: engine.store, user: user, defaults: defaults)
        if keepingData {
            try ownership.signOutKeepingData(in: context)
        } else {
            _ = try ownership.signOutRemovingData(habitsAreOnServer: habitsAreOnServer, in: context)
        }
    }

    /// Einschalten und Löschen vom Server, wie in den Einstellungen.
    var habitServer: HabitServerData {
        HabitServerData(backend: server.backend(for: user), store: SyncStateStore(user: user, directory: stateDirectory),
                        user: user, defaults: defaults)
    }

    @discardableResult
    func sync(force: Bool = false, localChanges: Bool = true) async throws -> SyncReport {
        var engine = engine
        engine.offersHabits = offersHabits
        // Wie die Antwort „Abgleichen“ auf die Frage der App.
        if syncsHabits, HabitSyncConsent.choice(for: user, in: defaults) == .undecided {
            do { try await habitServer.enable() } catch { HabitSyncConsent.forget(user, in: defaults) }
        }
        let epoch = syncsHabits ? HabitSyncConsent.epoch(for: user, in: defaults) : nil
        engine.habitEpoch = epoch
        engine.onHabitsErased = { [user, defaults] in
            if let epoch { HabitSyncConsent.markErased(epoch: epoch, for: user, in: defaults) }
        }
        engine.defaults = defaults
        engine.onHabitsChanged = { [weak self] in self?.habitChangeCalls += 1 }
        return try await engine.run(scope: user, context: context, force: force, localChanges: localChanges)
    }

    func lists() throws -> [ShoppingList] {
        try context.fetch(FetchDescriptor<ShoppingList>())
    }

    func items() throws -> [ShoppingListItem] {
        try context.fetch(FetchDescriptor<ShoppingListItem>())
    }

    func history() throws -> [ShoppingListItemHistory] {
        try context.fetch(FetchDescriptor<ShoppingListItemHistory>())
    }

    func tasks() throws -> [TodoTask] {
        try context.fetch(FetchDescriptor<TodoTask>())
    }
}

// MARK: - Tests

@MainActor
final class SyncEngineTests: XCTestCase {
    private let user = UUID()

    private func makeShopping(on device: Device, items: Int = 2) throws -> ShoppingList {
        let list = ShoppingList(name: "Wocheneinkauf")
        device.context.insert(list)
        for index in 0 ..< items {
            let item = ShoppingListItem(listID: list.id, name: "Artikel \(index)", quantity: 1.5, unit: "kg", sortOrder: index)
            item.update(isCompleted: index == 0)
            device.context.insert(item)
        }
        try device.context.save()
        return list
    }

    func testUploadsOnceAndThenNothingMore() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: user)
        _ = try makeShopping(on: device)
        device.context.insert(TodoList(name: "Aufgaben"))
        try device.context.save()

        let first = try await device.sync()
        XCTAssertEqual(first.uploaded, 4)
        let second = try await device.sync()
        XCTAssertEqual(second, SyncReport())
        XCTAssertEqual(server.liveIDs(.shoppingItems).count, 2)
    }

    func testSecondDeviceReceivesEverythingUnchangedAndUploadsNothing() async throws {
        let server = FakeSyncBackend()
        let first = try Device(backend: server, user: user)
        let source = try makeShopping(on: first)
        let todoList = TodoList(name: "Aufgaben")
        let task = TodoTask(listID: todoList.id, title: "Steuer", note: "Belege", dueDate: .now, priority: 2)
        first.context.insert(todoList)
        first.context.insert(task)
        try first.context.save()
        try await first.sync()

        let second = try Device(backend: server, user: user)
        let report = try await second.sync()
        XCTAssertEqual(report.received, 5)
        XCTAssertEqual(report.uploaded, 0)

        let copy = try XCTUnwrap(second.lists().first)
        XCTAssertEqual(copy.id, source.id)
        XCTAssertEqual(copy.name, "Wocheneinkauf")
        let items = try second.items().sorted { $0.sortOrder < $1.sortOrder }
        XCTAssertEqual(items.map(\.quantity), [1.5, 1.5])
        XCTAssertEqual(items.map(\.unit), ["kg", "kg"])
        XCTAssertEqual(items.map(\.isCompleted), [true, false])
        XCTAssertNotNil(items[0].completedAt)
        let copiedTask = try XCTUnwrap(second.tasks().first)
        XCTAssertEqual(copiedTask.priority, 2)
        XCTAssertEqual(copiedTask.note, "Belege")
        XCTAssertNotNil(copiedTask.dueDate)
    }

    func testChangesAndDeletionsTravelToTheOtherDevice() async throws {
        let server = FakeSyncBackend()
        let a = try Device(backend: server, user: user)
        let b = try Device(backend: server, user: user)
        _ = try makeShopping(on: a, items: 3)
        try await a.sync()
        try await b.sync()

        let renamed = try XCTUnwrap(a.items().first { $0.name == "Artikel 1" })
        renamed.update(name: "Hafermilch")
        a.context.delete(try XCTUnwrap(a.items().first { $0.name == "Artikel 2" }))
        try a.context.save()
        let upload = try await a.sync()
        XCTAssertEqual(upload.uploaded, 1)
        XCTAssertEqual(upload.deletedOnServer, 1)

        let download = try await b.sync()
        XCTAssertEqual(download.removedLocally, 1)
        XCTAssertEqual(Set(try b.items().map(\.name)), ["Artikel 0", "Hafermilch"])
    }

    func testDeletingAListTakesItsItemsAlong() async throws {
        let server = FakeSyncBackend()
        let a = try Device(backend: server, user: user)
        let b = try Device(backend: server, user: user)
        let list = try makeShopping(on: a)
        try await a.sync()
        try await b.sync()
        XCTAssertEqual(try b.items().count, 2)

        try ListDeletion.delete(list, in: a.context)
        try a.context.save()
        try await a.sync()
        try await b.sync()
        XCTAssertTrue(try b.lists().isEmpty)
        XCTAssertTrue(try b.items().isEmpty)
    }

    func testLocalChangeIsNotOverwrittenByDownloadAndWins() async throws {
        let server = FakeSyncBackend()
        let a = try Device(backend: server, user: user)
        let b = try Device(backend: server, user: user)
        _ = try makeShopping(on: a, items: 1)
        try await a.sync()
        try await b.sync()

        try XCTUnwrap(a.items().first).update(name: "Von A")
        try a.context.save()
        try await a.sync()
        try XCTUnwrap(b.items().first).update(name: "Von B")
        try b.context.save()
        try await b.sync()

        // B hat zuletzt hochgeladen und gewinnt; A übernimmt es.
        try await a.sync()
        XCTAssertEqual(try a.items().first?.name, "Von B")
        XCTAssertEqual(try b.items().first?.name, "Von B")
    }

    func testDeletedOnTheServerStaysDeletedEvenIfChangedElsewhere() async throws {
        let server = FakeSyncBackend()
        let a = try Device(backend: server, user: user)
        let b = try Device(backend: server, user: user)
        _ = try makeShopping(on: a, items: 1)
        try await a.sync()
        try await b.sync()

        a.context.delete(try XCTUnwrap(a.items().first))
        try a.context.save()
        try await a.sync()

        try XCTUnwrap(b.items().first).update(name: "Noch geändert")
        try b.context.save()
        try await b.sync()
        XCTAssertTrue(try b.items().isEmpty)
        XCTAssertTrue(server.liveIDs(.shoppingItems).isEmpty)
    }

    func testInterruptedUploadCanBeRepeatedWithoutDuplicates() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: user)
        _ = try makeShopping(on: device, items: 5)
        server.failAfterUpserts = 3

        do {
            try await device.sync()
            XCTFail("Der Abbruch muss gemeldet werden")
        } catch {}
        XCTAssertEqual(server.upsertedRows, 3)

        server.failAfterUpserts = nil
        try await device.sync()
        XCTAssertEqual(server.liveIDs(.shoppingLists).count, 1)
        XCTAssertEqual(server.liveIDs(.shoppingItems).count, 5)
        let again = try await device.sync()
        XCTAssertEqual(again, SyncReport())
    }

    func testMassDeletionIsHeldBackAndGoesThroughOnConfirmation() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: user, deletionLimit: 5)
        _ = try makeShopping(on: device, items: 10)
        try await device.sync()

        // Die Artikel sind plötzlich weg, die Liste nicht (zum Beispiel zurückgesetzt).
        try device.items().forEach(device.context.delete)
        try device.context.save()

        do {
            try await device.sync()
            XCTFail("Das Löschen von 10 Einträgen muss anhalten")
        } catch let error as SyncError {
            XCTAssertEqual(error, .tooManyDeletions(count: 10))
        }
        XCTAssertEqual(server.deleteCalls, 0)
        XCTAssertEqual(server.liveIDs(.shoppingItems).count, 10)

        // Ausweg: bestätigt gleicht der Abgleich trotzdem ab.
        let report = try await device.sync(force: true)
        XCTAssertEqual(report.deletedOnServer, 10)
        XCTAssertTrue(server.liveIDs(.shoppingItems).isEmpty)
    }

    func testDeletingABigListIsNotMassDeletion() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: user)
        let list = try makeShopping(on: device, items: 25)
        for index in 0 ..< 25 {
            device.context.insert(ShoppingListItemHistory(listID: list.id, name: "Name \(index)"))
        }
        try device.context.save()
        try await device.sync()

        try ListDeletion.delete(list, in: device.context)
        try device.context.save()
        let report = try await device.sync()
        XCTAssertEqual(report.deletedOnServer, 51)
        XCTAssertTrue(server.liveIDs(.shoppingLists).isEmpty)
        XCTAssertTrue(server.liveIDs(.shoppingItems).isEmpty)
        // Auch beim zweiten Mal bleibt nichts hängen.
        let again = try await device.sync()
        XCTAssertEqual(again, SyncReport())
    }

    func testDeletingAListAlsoRemovesItsRememberedNames() async throws {
        let server = FakeSyncBackend()
        let a = try Device(backend: server, user: user)
        let b = try Device(backend: server, user: user)
        let list = try makeShopping(on: a, items: 1)
        let other = ShoppingList(name: "Andere")
        a.context.insert(other)
        a.context.insert(ShoppingListItemHistory(listID: list.id, name: "Milch"))
        a.context.insert(ShoppingListItemHistory(listID: other.id, name: "Brot"))
        try a.context.save()
        try await a.sync()
        try await b.sync()

        try ListDeletion.delete(list, in: a.context)
        try a.context.save()
        XCTAssertEqual(try a.history().map(\.name), ["Brot"])
        try await a.sync()
        XCTAssertEqual(server.liveIDs(.shoppingHistory).count, 1)
        try await b.sync()
        XCTAssertEqual(try b.history().map(\.name), ["Brot"])
    }

    func testInterruptedDownloadDoesNotLoseNewerChangeFromAnotherDevice() async throws {
        let server = FakeSyncBackend()
        let a = try Device(backend: server, user: user)
        let b = try Device(backend: server, user: user)
        _ = try makeShopping(on: a, items: 1)
        try await a.sync()
        try await b.sync()

        try XCTUnwrap(a.items().first).update(name: "V2")
        try a.context.save()
        try await a.sync()

        // B lädt V2, bricht aber bei einer späteren Tabelle ab.
        server.failRowsOnce = .todoTasks
        do {
            try await b.sync()
            XCTFail("Der Abbruch muss gemeldet werden")
        } catch {}
        XCTAssertEqual(try b.items().first?.name, "V2")

        try XCTUnwrap(a.items().first).update(name: "V3")
        try a.context.save()
        try await a.sync()

        try await b.sync()
        try await a.sync()
        XCTAssertEqual(try a.items().first?.name, "V3")
        XCTAssertEqual(try b.items().first?.name, "V3")
    }

    func testSecondAccountDoesNotReceiveTheFirstAccountsLists() async throws {
        let server = FakeSyncBackend()
        let other = UUID()
        let device = try Device(backend: server, user: user)
        _ = try makeShopping(on: device, items: 3)
        try await device.sync()
        XCTAssertEqual(server.liveIDs(.shoppingItems, owner: user).count, 3)

        // Abmelden ohne Löschen, ein anderes Konto meldet sich an.
        device.signIn(as: other)
        let report = try await device.sync()
        XCTAssertEqual(report, SyncReport())
        XCTAssertTrue(server.liveIDs(.shoppingLists, owner: other).isEmpty)
        XCTAssertTrue(server.liveIDs(.shoppingItems, owner: other).isEmpty)

        // Eigenes des zweiten Kontos geht hoch, Fremdes bleibt liegen.
        device.context.insert(ShoppingList(name: "Neu"))
        try device.context.save()
        let second = try await device.sync()
        XCTAssertEqual(second.uploaded, 1)
        XCTAssertEqual(server.liveIDs(.shoppingLists, owner: other).count, 1)
        XCTAssertEqual(try device.lists().count, 2)

        // Das erste Konto kehrt zurück: seine Listen laufen weiter, die fremde bleibt draußen.
        device.signIn(as: user)
        let back = try await device.sync()
        XCTAssertEqual(back.uploaded, 0)
        XCTAssertEqual(server.liveIDs(.shoppingLists, owner: user).count, 1)
        XCTAssertEqual(server.liveIDs(.shoppingItems, owner: user).count, 3)
    }

    func testRemovingLocalDataOnSignOutLetsTheAccountComeBackFromTheServer() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: user)
        _ = try makeShopping(on: device, items: 3)
        device.context.insert(ShoppingListItemHistory(listID: try XCTUnwrap(device.lists().first).id, name: "Milch"))
        device.context.insert(TodoList(name: "Aufgaben"))
        try device.context.save()
        try await device.sync()

        try device.signOut(keepingData: false)
        XCTAssertTrue(try device.lists().isEmpty)
        XCTAssertTrue(try device.items().isEmpty)
        XCTAssertTrue(try device.history().isEmpty)

        // Dasselbe Konto später wieder: alles kommt zurück, nichts wird auf dem Server gelöscht.
        let report = try await device.sync()
        XCTAssertEqual(report.deletedOnServer, 0)
        XCTAssertEqual(try device.items().count, 3)
        XCTAssertEqual(server.liveIDs(.shoppingItems).count, 3)
    }

    func testItemWithoutItsListStaysLocalAndDoesNotBreakTheUpload() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: user)
        device.context.insert(ShoppingListItem(listID: UUID(), name: "Verwaist"))
        device.context.insert(ShoppingList(name: "Echt"))
        try device.context.save()

        let report = try await device.sync()
        XCTAssertEqual(report.uploaded, 1)
        XCTAssertTrue(server.liveIDs(.shoppingItems).isEmpty)
        XCTAssertEqual(try device.items().count, 1)
    }

    func testQuantitiesSurviveTheRoundTripWithoutRoundingErrors() async throws {
        let server = FakeSyncBackend()
        let a = try Device(backend: server, user: user)
        let b = try Device(backend: server, user: user)
        let list = ShoppingList(name: "Menge")
        a.context.insert(list)
        for quantity in [0.1, 0.25, 1.2, 1000, 0.333] {
            a.context.insert(ShoppingListItem(listID: list.id, name: "q\(quantity)", quantity: quantity))
        }
        try a.context.save()
        try await a.sync()
        try await b.sync()
        let received = try b.items().map(\.quantity).sorted()
        XCTAssertEqual(received, [0.1, 0.25, 0.333, 1.2, 1000])
        let second = try await b.sync()
        XCTAssertEqual(second.uploaded, 0)
    }
}
// MARK: - Haushalt

@MainActor
final class SyncHouseholdTests: XCTestCase {
    private let anna = UUID()
    private let sophie = UUID()
    private let household = UUID()

    private func setUpShared() async throws -> (FakeSyncBackend, Device, Device, ShoppingList) {
        let server = FakeSyncBackend()
        server.addMember(anna, to: household)
        server.addMember(sophie, to: household)
        let a = try Device(backend: server, user: anna)
        let s = try Device(backend: server, user: sophie)
        let list = ShoppingList(name: "Wocheneinkauf")
        a.context.insert(list)
        a.context.insert(ShoppingListItem(listID: list.id, name: "Milch"))
        a.context.insert(ShoppingListItem(listID: list.id, name: "Brot"))
        try a.context.save()
        try await a.sync()
        server.shareShoppingList(list.id, owner: anna, into: household)
        return (server, a, s, list)
    }

    func testSharedListArrivesAtTheOtherPerson() async throws {
        let (_, a, s, original) = try await setUpShared()
        try await a.sync()
        try await s.sync()

        // Annas persönliche Liste ist durch die Kopie im Haushalt ersetzt.
        XCTAssertEqual(try a.lists().count, 1)
        XCTAssertNotEqual(try a.lists().first?.id, original.id)
        XCTAssertEqual(try s.lists().map(\.name), ["Wocheneinkauf"])
        XCTAssertEqual(try s.items().map(\.name).sorted(), ["Brot", "Milch"])
    }

    func testTickOffTravelsBothWays() async throws {
        let (server, a, s, _) = try await setUpShared()
        try await a.sync()
        try await s.sync()

        let milk = try XCTUnwrap(s.items().first { $0.name == "Milch" })
        milk.update(isCompleted: true)
        try s.context.save()
        let upload = try await s.sync()
        XCTAssertEqual(upload.uploaded, 1)
        XCTAssertEqual(server.householdLiveIDs(.shoppingItems, household: household).count, 2)

        try await a.sync()
        XCTAssertEqual(try a.items().first { $0.name == "Milch" }?.isCompleted, true)
    }

    func testNewItemInSharedListGoesToTheHousehold() async throws {
        let (server, a, s, _) = try await setUpShared()
        try await a.sync()
        try await s.sync()

        let list = try XCTUnwrap(s.lists().first)
        s.context.insert(ShoppingListItem(listID: list.id, name: "Eier"))
        try s.context.save()
        try await s.sync()

        XCTAssertEqual(server.householdLiveIDs(.shoppingItems, household: household).count, 3)
        try await a.sync()
        XCTAssertTrue(try a.items().contains { $0.name == "Eier" })
    }

    func testPersonalListStaysPersonal() async throws {
        let (server, a, s, _) = try await setUpShared()
        let own = ShoppingList(name: "Nur für mich")
        a.context.insert(own)
        try a.context.save()
        try await a.sync()
        try await s.sync()

        XCTAssertFalse(try s.lists().contains { $0.name == "Nur für mich" })
        XCTAssertEqual(server.liveIDs(.shoppingLists, owner: anna).count, 2)
    }

    func testLeavingRemovesTheHouseholdFromTheDevice() async throws {
        let (server, a, s, _) = try await setUpShared()
        try await a.sync()
        try await s.sync()
        XCTAssertEqual(try s.lists().count, 1)

        server.removeMember(sophie, from: household)
        let report = try await s.sync()
        XCTAssertEqual(try s.lists().count, 0)
        XCTAssertEqual(try s.items().count, 0)
        XCTAssertGreaterThan(report.removedLocally, 0)
        // Nichts davon wird beim nächsten Mal zurückgeschickt.
        let again = try await s.sync()
        XCTAssertEqual(again.uploaded, 0)
        XCTAssertEqual(try a.lists().count, 1)
    }

    func testPersonalAndSharedDeletionsDoNotMix() async throws {
        let (_, a, s, _) = try await setUpShared()
        try await a.sync()
        try await s.sync()

        // Sophie löscht ihre Kopie der gemeinsamen Liste samt Artikeln.
        for item in try s.items() { s.context.delete(item) }
        for list in try s.lists() { s.context.delete(list) }
        try s.context.save()
        try await s.sync(force: true)

        try await a.sync()
        XCTAssertEqual(try a.lists().count, 0)
    }
}

// MARK: - Abfrage ohne lokale Änderung

/// Bei offener App fragt der Abgleich regelmäßig nach. Hat sich hier
/// nichts geändert, entfällt das Vergleichen der lokalen Zeilen; Änderungen
/// anderer kommen trotzdem an, und nichts geht verloren.
@MainActor
final class SyncQuietRunTests: XCTestCase {
    private let user = UUID()
    private let anna = UUID()
    private let sophie = UUID()
    private let household = UUID()

    func testChangesOfOthersStillArriveWithoutLocalChanges() async throws {
        let server = FakeSyncBackend()
        let a = try Device(backend: server, user: user)
        let b = try Device(backend: server, user: user)
        let list = ShoppingList(name: "Einkauf")
        a.context.insert(list)
        a.context.insert(ShoppingListItem(listID: list.id, name: "Milch"))
        try a.context.save()
        try await a.sync()
        try await b.sync()

        let milk = try XCTUnwrap(a.items().first)
        milk.update(name: "Hafermilch")
        a.context.insert(ShoppingListItem(listID: list.id, name: "Brot"))
        try a.context.save()
        try await a.sync()

        let report = try await b.sync(localChanges: false)
        XCTAssertEqual(report.received, 2)
        XCTAssertEqual(report.uploaded, 0)
        XCTAssertEqual(Set(try b.items().map(\.name)), ["Hafermilch", "Brot"])
        // Danach ist auch beim vollständigen Vergleich nichts offen.
        let full = try await b.sync()
        XCTAssertEqual(full, SyncReport())
    }

    func testQuietRunSkipsOnlyTheComparisonAndTheNextFullRunUploads() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: user)
        let list = ShoppingList(name: "Einkauf")
        device.context.insert(list)
        try device.context.save()
        try await device.sync()
        // Die eigenen Zeilen kommen einmal zurück; danach ist es ruhig.
        try await device.sync()

        // Gespeichert, aber (falsch) ohne Merker abgefragt: nichts geht hoch,
        // aber auch nichts verloren. Der Merker sorgt in der App für den nächsten Lauf.
        device.context.insert(ShoppingListItem(listID: list.id, name: "Eier"))
        try device.context.save()
        let quiet = try await device.sync(localChanges: false)
        XCTAssertEqual(quiet.uploaded, 0)
        XCTAssertEqual(server.upsertedRows, 1)

        let full = try await device.sync(localChanges: true)
        XCTAssertEqual(full.uploaded, 1)
        XCTAssertEqual(server.liveIDs(.shoppingItems).count, 1)
    }

    func testQuietRunStillUploadsWhenTheServerSentSomething() async throws {
        let server = FakeSyncBackend()
        let a = try Device(backend: server, user: user)
        let b = try Device(backend: server, user: user)
        try await b.sync()

        // Ein Eintrag wartet auf seine Liste, die erst vom anderen Gerät kommt.
        let list = ShoppingList(name: "Einkauf")
        b.context.insert(ShoppingListItem(listID: list.id, name: "Wartet"))
        try b.context.save()
        try await b.sync()
        XCTAssertTrue(server.liveIDs(.shoppingItems).isEmpty)

        let copy = ShoppingList(name: "Einkauf")
        copy.id = list.id
        a.context.insert(copy)
        try a.context.save()
        try await a.sync()

        let report = try await b.sync(localChanges: false)
        XCTAssertEqual(report.received, 1)
        XCTAssertEqual(report.uploaded, 1)
        XCTAssertEqual(server.liveIDs(.shoppingItems).count, 1)
    }

    func testDeletionsStillTravelAfterQuietRuns() async throws {
        let server = FakeSyncBackend()
        let a = try Device(backend: server, user: user)
        let b = try Device(backend: server, user: user)
        let list = ShoppingList(name: "Einkauf")
        a.context.insert(list)
        a.context.insert(ShoppingListItem(listID: list.id, name: "Milch"))
        a.context.insert(ShoppingListItem(listID: list.id, name: "Brot"))
        try a.context.save()
        try await a.sync()
        try await b.sync()
        try await a.sync(localChanges: false)

        a.context.delete(try XCTUnwrap(a.items().first { $0.name == "Brot" }))
        try a.context.save()
        let upload = try await a.sync(localChanges: true)
        XCTAssertEqual(upload.deletedOnServer, 1)

        let download = try await b.sync(localChanges: false)
        XCTAssertEqual(download.removedLocally, 1)
        XCTAssertEqual(try b.items().map(\.name), ["Milch"])
        // Das Löschen auf b schickt nichts zurück.
        let again = try await b.sync()
        XCTAssertEqual(again.uploaded + again.deletedOnServer, 0)
    }

    func testHouseholdChangesArriveInQuietRuns() async throws {
        let server = FakeSyncBackend()
        server.addMember(anna, to: household)
        server.addMember(sophie, to: household)
        let a = try Device(backend: server, user: anna)
        let s = try Device(backend: server, user: sophie)
        let list = ShoppingList(name: "Wocheneinkauf")
        a.context.insert(list)
        a.context.insert(ShoppingListItem(listID: list.id, name: "Milch"))
        try a.context.save()
        try await a.sync()
        server.shareShoppingList(list.id, owner: anna, into: household)
        try await a.sync()
        try await s.sync()

        let shared = try XCTUnwrap(a.lists().first)
        a.context.insert(ShoppingListItem(listID: shared.id, name: "Brot"))
        try a.context.save()
        try await a.sync()

        let report = try await s.sync(localChanges: false)
        XCTAssertEqual(report.received, 1)
        XCTAssertEqual(Set(try s.items().map(\.name)), ["Milch", "Brot"])
    }

    func testForceAlwaysCompares() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: user)
        device.context.insert(ShoppingList(name: "Einkauf"))
        try device.context.save()
        let report = try await device.sync(force: true, localChanges: false)
        XCTAssertEqual(report.uploaded, 1)
    }

    func testFirstRunOfAnAccountAlwaysCompares() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: user)
        device.context.insert(ShoppingList(name: "Einkauf"))
        try device.context.save()
        // Noch kein Konto auf diesem Gerät: auch ohne Merker wird alles verglichen.
        let report = try await device.sync(localChanges: false)
        XCTAssertEqual(report.uploaded, 1)
    }

    // MARK: Merker

    func testLocalChangesFlag() {
        var flag = SyncLocalChanges()
        XCTAssertTrue(flag.beginRun(), "der erste Lauf vergleicht alles")
        XCTAssertFalse(flag.beginRun())
        flag.saved()
        XCTAssertTrue(flag.beginRun())
        // Gescheitert: beim nächsten Mal wieder vollständig.
        flag.runFailed()
        XCTAssertTrue(flag.beginRun())
        XCTAssertFalse(flag.beginRun())
    }

    // MARK: Fingerabdruck

    func testFingerprintIsUnchanged() {
        func reference(_ row: SyncRow) -> String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let data = (try? encoder.encode(row)) ?? Data()
            return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        let rows: [SyncRow] = [
            [:],
            ["id": .string("a"), "name": .string("Milch"), "quantity": .number(Decimal(string: "1.5")!), "is_completed": .bool(true),
             "completed_at": .null, "sort_order": .int(3)],
            ["name": .string("Äpfel & Brötchen „frisch“"), "points": .int(-1)],
        ]
        for row in rows {
            XCTAssertEqual(SyncFingerprint.of(row), reference(row))
        }
        let sample = rows[1]
        let clock = ContinuousClock()
        let before = clock.measure { for _ in 0 ..< 2000 { _ = reference(sample) } }
        let after = clock.measure { for _ in 0 ..< 2000 { _ = SyncFingerprint.of(sample) } }
        print("Messung Fingerabdruck (2000 Zeilen): vorher \(before), nachher \(after)")
    }

    // MARK: Messung

    func testQuietRunMeasurement() async throws {
        let server = FakeSyncBackend()
        let device = try Device(backend: server, user: user)
        for number in 0 ..< 10 {
            let list = ShoppingList(name: "Liste \(number)")
            device.context.insert(list)
            for item in 0 ..< 150 {
                device.context.insert(ShoppingListItem(listID: list.id, name: "Artikel \(item)", sortOrder: item))
            }
        }
        try device.context.save()
        try await device.sync()
        // Die eigenen Zeilen kommen einmal zurück; erst danach messen.
        try await device.sync()

        let clock = ContinuousClock()
        let before = try await clock.measure { try await device.sync(localChanges: true) }
        let after = try await clock.measure { try await device.sync(localChanges: false) }
        print("Messung Abgleich ohne Änderung (1510 Zeilen): vorher \(before), nachher \(after)")
        XCTAssertLessThan(after, before)
    }
}
#endif
