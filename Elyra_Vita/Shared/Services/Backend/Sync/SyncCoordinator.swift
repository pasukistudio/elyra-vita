// Noch nicht veröffentlicht: gibt es nur im Debug-Build.
#if DEBUG
import Foundation
import Observation
import OSLog
import SwiftData
import Supabase

/// Startet den Abgleich für das angemeldete Konto und merkt sich das Ergebnis
/// für die Anzeige.
@MainActor
@Observable
final class SyncCoordinator {
    private(set) var isSyncing = false
    private(set) var lastReport: SyncReport?
    private(set) var lastSyncAt: Date?
    var errorMessage: String?

    private let logger = Logger(subsystem: "de.pasukistudio.elyra-vita", category: "Sync")

    /// Zeigt, wann zuletzt abgeglichen wurde, auch nach einem Neustart.
    func loadLastSync() async {
        guard let user = try? await BackendClient.shared.auth.session.user.id else { return }
        lastSyncAt = SyncStateStore(user: user).load().lastSyncAt
    }

    func sync(context: ModelContext) async {
        guard !isSyncing else { return }
        isSyncing = true
        errorMessage = nil
        defer { isSyncing = false }
        do {
            let user = try await BackendClient.shared.auth.session.user.id
            let engine = SyncEngine(backend: SupabaseSyncBackend(), store: SyncStateStore(user: user))
            lastReport = try await engine.run(scope: user, context: context)
            lastSyncAt = .now
        } catch {
            logger.error("Abgleich fehlgeschlagen: \(error.localizedDescription)")
            errorMessage = error.localizedDescription
        }
    }
}
#endif
