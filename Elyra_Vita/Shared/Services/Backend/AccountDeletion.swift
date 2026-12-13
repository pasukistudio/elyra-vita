import AuthenticationServices
import Foundation

/// Was beim Löschen mit "Mit Apple anmelden" passiert.
enum AppleRevocation: Equatable {
    case notNeeded
    case revoked
    /// Das Konto wird trotzdem gelöscht; die Person erfährt, wie sie die
    /// Anmeldung selbst beendet.
    case failed

    static let manualHint = "Dein Konto ist gelöscht. Die Anmeldung mit Apple ließ sich nicht widerrufen. Du kannst sie selbst beenden: Einstellungen > dein Name > Anmelden & Sicherheit > Mit Apple anmelden > Elyra Vita."

    /// Wirft nur beim Abbrechen, damit dann nichts gelöscht wird.
    static func run(
        usesApple: Bool,
        code: () async throws -> String,
        revoke: (String) async throws -> Void
    ) async throws -> AppleRevocation {
        guard usesApple else { return .notNeeded }
        do {
            try await revoke(try await code())
            return .revoked
        } catch let error as ASAuthorizationError where error.code == .canceled {
            throw error
        } catch {
            return .failed
        }
    }
}

nonisolated enum AccountDeletion {
    /// Die Zeilen auf diesem Gerät, die nach dem Löschen bei anderen
    /// Mitgliedern weiterleben. Sie müssen hier weg: Ein neues Konto könnte
    /// sie mit denselben IDs nicht mehr hochladen.
    static func sharedRows(in state: SyncState, households: Set<String>) -> [SyncTable: [String]] {
        var result: [SyncTable: [String]] = [:]
        for (key, household) in state.householdOf where households.contains(household) {
            let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2, let table = SyncTable(rawValue: parts[0]) else { continue }
            result[table, default: []].append(parts[1])
        }
        return result
    }
}
