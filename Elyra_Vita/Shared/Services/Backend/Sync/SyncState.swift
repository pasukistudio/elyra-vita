// Noch nicht veröffentlicht: gibt es nur im Debug-Build.
#if DEBUG
import CryptoKit
import Foundation

/// Was dieses Gerät vom Server weiß: der Stand des Änderungszählers und je
/// Zeile ein Fingerabdruck des zuletzt abgeglichenen Inhalts.
struct SyncState: Codable, Equatable {
    /// Bis zu dieser Nummer ist alles heruntergeladen.
    var cursor = 0
    /// "Tabelle/ID" zum Fingerabdruck der Zeile beim letzten Abgleich.
    var fingerprints: [String: String] = [:]
    var lastSyncAt: Date?

    static func key(_ table: SyncTable, _ id: String) -> String {
        "\(table.rawValue)/\(id)"
    }
}

/// Fingerabdruck einer Zeile: gleicher Inhalt, gleicher Wert.
nonisolated enum SyncFingerprint {
    static func of(_ row: SyncRow) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(row)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// Eine Datei je Konto, damit ein Kontowechsel nichts vermischt.
struct SyncStateStore {
    let url: URL

    init(user: UUID, directory: URL? = nil) {
        let base = directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        url = base.appendingPathComponent("SyncState-\(SyncFormat.key(user)).json")
    }

    func load() -> SyncState {
        guard let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(SyncState.self, from: data) else { return SyncState() }
        return state
    }

    func save(_ state: SyncState) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try JSONEncoder().encode(state).write(to: url, options: .atomic)
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}
#endif
