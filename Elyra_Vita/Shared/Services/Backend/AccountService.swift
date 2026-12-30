import AuthenticationServices
import CryptoKit
import Foundation
import Observation
import OSLog
import Supabase
import SwiftData

/// Anmeldung am Server. Die App funktioniert weiter ohne Konto und ohne Netz;
/// das Anmelden ändert an den lokalen Daten nichts.
@MainActor
@Observable
final class AccountService {
    private(set) var email: String?
    private(set) var isSignedIn = false
    private(set) var isWorking = false
    var errorMessage: String?
    /// Meldung nach dem Löschen, falls Apple den Widerruf nicht angenommen hat.
    var deletionHint: String?

    private var nonce: String?
    private let logger = Logger(subsystem: "de.pasukistudio.elyra-vita", category: "Account")
    private var client: SupabaseClient {
        BackendClient.shared
    }

    var isAvailable: Bool {
        BackendClient.isConfigured
    }

    /// Folgt der gespeicherten Sitzung, bis die aufrufende Aufgabe endet.
    func observeSession() async {
        guard isAvailable else { return }
        for await (_, session) in client.auth.authStateChanges {
            // Eine gespeicherte Anmeldung zählt: Offline ist nicht abgemeldet.
            let stored = session ?? client.auth.currentSession
            isSignedIn = client.auth.currentSession != nil
            email = stored?.user.email
        }
    }

    func prepare(_ request: ASAuthorizationAppleIDRequest) {
        let value = Self.makeNonce()
        nonce = value
        request.requestedScopes = [.email]
        request.nonce = Self.sha256(value)
    }

    func completeAppleSignIn(_ result: Result<ASAuthorization, Error>) async {
        switch result {
        case let .failure(error):
            // Das Schließen des Fensters ist keine Fehlermeldung wert.
            if (error as? ASAuthorizationError)?.code != .canceled {
                report(error)
            }
        case let .success(authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let data = credential.identityToken,
                  let token = String(data: data, encoding: .utf8),
                  let nonce
            else {
                errorMessage = "Apple hat keine gültige Anmeldung geliefert."
                return
            }
            await perform {
                try await client.auth.signInWithIdToken(
                    credentials: .init(provider: .apple, idToken: token, nonce: nonce)
                )
            }
        }
    }

    func sendCode(to email: String) async -> Bool {
        await perform {
            try await client.auth.signInWithOTP(email: email)
        }
    }

    func verify(code: String, email: String) async {
        await perform {
            try await client.auth.verifyOTP(email: email, token: code, type: .email)
        }
    }

    func signOut() async {
        await perform {
            try await client.auth.signOut()
        }
    }

    /// Löscht das Konto samt seiner Daten auf dem Server. Eigene Listen und alle
    /// anderen Daten auf dem Gerät bleiben, geteilte Listen gehen an die
    /// anderen Mitglieder. `appleCode` meldet noch einmal bei Apple an; nur so
    /// lässt sich die Anmeldung widerrufen.
    func deleteAccount(context: ModelContext, appleCode: () async throws -> String) async {
        isWorking = true
        errorMessage = nil
        deletionHint = nil
        defer { isWorking = false }
        // Noch nicht Hochgeladenes in geteilten Listen soll die anderen erreichen.
        await SyncCoordinator.shared.sync(context: context)
        do {
            try await SyncCoordinator.shared.withoutSync {
                let user = try await client.auth.session.user
                let sole = try await soleHouseholds(of: user.id)
                let usesApple = user.identities?.contains { $0.provider == "apple" } ?? false
                let revocation = try await AppleRevocation.run(usesApple: usesApple, code: appleCode) { code in
                    try await client.functions.invoke("revoke-apple", options: FunctionInvokeOptions(
                        body: ["code": code, "client_id": Bundle.main.bundleIdentifier ?? ""]
                    ))
                }
                do {
                    try await client.rpc("delete_account").execute()
                } catch {
                    // Die Antwort kann verloren gehen, obwohl gelöscht wurde.
                    guard await isAccountGone() else { throw error }
                }
                forgetAccount(user.id, soleHouseholds: sole, context: context)
                // Die Geräte-Kennungen hat der Server mit dem Konto gelöscht.
                PushRegistration.shared.accountDeleted()
                // Die Sitzung gehört zu keinem Konto mehr; nur hier entfernen.
                try? await client.auth.signOut(scope: .local)
                if revocation == .failed { deletionHint = AppleRevocation.manualHint }
            }
        } catch let error as ASAuthorizationError where error.code == .canceled {
            // Abgebrochen: Es ist nichts gelöscht.
        } catch {
            report(error)
        }
    }

    /// Haushalte, in denen nur diese Person ist. Gemerkt für den Fall, dass ein
    /// erster Versuch das Konto schon gelöscht hat und der zweite sie nicht
    /// mehr sieht.
    private func soleHouseholds(of user: UUID) async throws -> Set<String> {
        struct Member: Decodable { let household_id: UUID; let user_id: UUID }
        let members: [Member] = try await client.from("household_members")
            .select("household_id,user_id").execute().value
        let shared = Set(members.filter { $0.user_id != user }.map { SyncFormat.key($0.household_id) })
        let key = Self.soleHouseholdsKey(user)
        let sole = Set(members.map { SyncFormat.key($0.household_id) })
            .union(UserDefaults.standard.stringArray(forKey: key) ?? [])
            .subtracting(shared)
        UserDefaults.standard.set(Array(sole), forKey: key)
        return sole
    }

    private static func soleHouseholdsKey(_ user: UUID) -> String {
        "accountDeletion.soleHouseholds.\(SyncFormat.key(user))"
    }

    private func isAccountGone() async -> Bool {
        do {
            _ = try await client.auth.user()
            return false
        } catch let error as AuthError {
            return [.userNotFound, .sessionNotFound].contains(error.errorCode)
        } catch {
            return false
        }
    }

    private func forgetAccount(_ user: UUID, soleHouseholds: Set<String>, context: ModelContext) {
        let store = SyncStateStore(user: user)
        let state = store.load()
        do {
            for (table, ids) in AccountDeletion.rowsToRemove(in: state, soleHouseholds: soleHouseholds) {
                try SyncLocalStore.delete(ids: ids, from: table, in: context)
            }
            // Erledigungen kommen nur über ein Konto im Haushalt; ohne Konto bleibt keine.
            try SyncLocalStore.removeCompletions(keeping: nil, in: context)
            try context.save()
            // Was einem früheren Konto gehört, darf auch ein neues nicht bekommen.
            try store.saveForeign(state.ignored)
            // Ohne Besitzer gehören die übrigen Listen einem späteren neuen Konto.
            try store.updateHabitOwners { $0.forget(user) }
            store.remove()
            HabitSyncConsent.forget(user)
        } catch {
            // Stand und Besitzer bleiben: So lädt kein späteres Konto etwas davon hoch.
            context.rollback()
            logger.error("Aufräumen nach dem Löschen fehlgeschlagen: \(error.localizedDescription)")
        }
        UserDefaults.standard.removeObject(forKey: Self.soleHouseholdsKey(user))
    }

    @discardableResult
    private func perform(_ operation: () async throws -> some Any) async -> Bool {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            _ = try await operation()
            return true
        } catch {
            report(error)
            return false
        }
    }

    private func report(_ error: Error) {
        logger.error("Konto-Aktion fehlgeschlagen: \(error.localizedDescription)")
        errorMessage = error.localizedDescription
    }

    /// Zufallswert, der Apples Token an diesen Anmeldeversuch bindet.
    static func makeNonce() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { bytes in
            bytes.map { String(format: "%02x", $0) }.joined()
        }
    }

    static func sha256(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}
