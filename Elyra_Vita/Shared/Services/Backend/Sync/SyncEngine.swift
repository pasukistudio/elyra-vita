// Noch nicht veröffentlicht: gibt es nur im Debug-Build.
#if DEBUG
import Foundation
import SwiftData

struct SyncReport: Equatable {
    var uploaded = 0
    var deletedOnServer = 0
    var received = 0
    var removedLocally = 0
}

enum SyncError: Error, LocalizedError, Equatable {
    case tooManyDeletions(count: Int)

    var errorDescription: String? {
        switch self {
        case let .tooManyDeletions(count):
            "Abgleich angehalten: \(count) Einträge würden auf einmal auf dem Server gelöscht."
        }
    }
}

/// Gleicht SwiftData mit dem Server ab.
///
/// - Erst herunterladen, dann hochladen. Eine Zeile, die hier seit dem letzten
///   Abgleich geändert wurde, wird nicht überschrieben und danach hochgeladen:
///   Pro Zeile gewinnt die zuletzt eingetroffene ganze Zeile.
/// - Auf dem Server gelöscht bleibt gelöscht.
/// - Jeder Schritt darf wiederholt werden; der Zustand wird nach jeder Tabelle
///   gesichert.
struct SyncEngine {
    let backend: SyncBackend
    let store: SyncStateStore
    /// Ab so vielen Löschungen auf einmal (und mehr als der Hälfte) hält der Abgleich an.
    var deletionLimit = 20

    @MainActor
    func run(scope: UUID, context: ModelContext) async throws -> SyncReport {
        var state = store.load()
        var report = SyncReport()

        // Zuerst den Zählerstand, dann die Zeilen: Was dazwischen geändert wird,
        // kommt beim nächsten Mal.
        let upTo = try await backend.sequence(of: scope)
        var deletedRemotely: Set<String> = []

        if upTo > state.cursor {
            for table in SyncTable.allCases {
                let rows = try await backend.rows(table, scope: scope, after: state.cursor, upTo: upTo)
                try receive(rows, table: table, state: &state, context: context,
                            report: &report, deletedRemotely: &deletedRemotely)
            }
            state.cursor = upTo
            try store.save(state)
        }

        try await upload(state: &state, context: context, report: &report, deletedRemotely: deletedRemotely)
        state.lastSyncAt = .now
        try store.save(state)
        return report
    }

    // MARK: - Herunterladen

    @MainActor
    private func receive(
        _ rows: [SyncRow], table: SyncTable, state: inout SyncState, context: ModelContext,
        report: inout SyncReport, deletedRemotely: inout Set<String>
    ) throws {
        guard !rows.isEmpty else { return }
        var local = try SyncLocalStore.rows(of: table, in: context)
        var toRemove: [String] = []
        // ID zum Fingerabdruck davor (leer, wenn die Zeile neu ist).
        var applied: [String: String] = [:]

        for row in rows {
            guard let id = row.string("id")?.lowercased() else { continue }
            let key = SyncState.key(table, id)

            if row.isDeleted {
                if local[id] != nil { toRemove.append(id) }
                state.fingerprints[key] = nil
                deletedRemotely.insert(key)
                continue
            }

            let known = state.fingerprints[key]
            if let current = local[id] {
                // Hier geändert, noch nicht hochgeladen: der lokale Stand gewinnt.
                if let known, SyncFingerprint.of(current) != known { continue }
            } else if known != nil {
                // Hier gelöscht, noch nicht gemeldet: das Löschen gewinnt.
                continue
            }
            try SyncLocalStore.apply(row, to: table, in: context)
            applied[id] = local[id].map(SyncFingerprint.of) ?? ""
        }

        try SyncLocalStore.delete(ids: toRemove, from: table, in: context)
        report.removedLocally += toRemove.count
        try context.save()

        // Fingerabdruck des Stands, wie er jetzt lokal liegt.
        local = try SyncLocalStore.rows(of: table, in: context)
        for (id, before) in applied {
            guard let row = local[id] else { continue }
            let after = SyncFingerprint.of(row)
            state.fingerprints[SyncState.key(table, id)] = after
            // Die eigenen Änderungen kommen noch einmal zurück: sie zählen nicht.
            if after != before { report.received += 1 }
        }
    }

    // MARK: - Hochladen

    @MainActor
    private func upload(
        state: inout SyncState, context: ModelContext, report: inout SyncReport,
        deletedRemotely: Set<String>
    ) async throws {
        var localByTable: [SyncTable: [String: SyncRow]] = [:]
        for table in SyncTable.allCases {
            localByTable[table] = try SyncLocalStore.rows(of: table, in: context)
        }

        // Schutz: nicht viele Einträge auf einmal auf dem Server löschen.
        var deletions: [SyncTable: [String]] = [:]
        var known = 0
        for table in SyncTable.allCases {
            let prefix = "\(table.rawValue)/"
            let ids = state.fingerprints.keys.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
            known += ids.count
            deletions[table] = ids.filter { localByTable[table]?[$0] == nil }
        }
        let total = deletions.values.reduce(0) { $0 + $1.count }
        if total > deletionLimit, total * 2 > known {
            throw SyncError.tooManyDeletions(count: total)
        }

        for table in SyncTable.allCases {
            let local = localByTable[table] ?? [:]
            let parentIDs = table.parent.flatMap { localByTable[$0] }.map { Set($0.keys) }

            var changed: [(id: String, row: SyncRow, fingerprint: String)] = []
            for (id, row) in local {
                let key = SyncState.key(table, id)
                if deletedRemotely.contains(key) { continue }
                // Ohne Liste lässt der Server den Eintrag nicht zu; er bleibt hier.
                if let parentIDs, let parent = row.uuid("list_id"), !parentIDs.contains(SyncFormat.key(parent)) { continue }
                let fingerprint = SyncFingerprint.of(row)
                if state.fingerprints[key] != fingerprint { changed.append((id, row, fingerprint)) }
            }
            changed.sort { $0.id < $1.id }

            for start in stride(from: 0, to: changed.count, by: 200) {
                let batch = Array(changed[start ..< min(start + 200, changed.count)])
                try await backend.upsert(batch.map(\.row), into: table)
                for item in batch {
                    state.fingerprints[SyncState.key(table, item.id)] = item.fingerprint
                }
                report.uploaded += batch.count
                try store.save(state)
            }

            if let ids = deletions[table], !ids.isEmpty {
                try await backend.markDeleted(ids, in: table)
                for id in ids {
                    state.fingerprints[SyncState.key(table, id)] = nil
                }
                report.deletedOnServer += ids.count
                try store.save(state)
            }
        }
    }
}
#endif
