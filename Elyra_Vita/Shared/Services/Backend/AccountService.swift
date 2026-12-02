// Noch nicht veröffentlicht: gibt es nur im Debug-Build.
#if DEBUG
import AuthenticationServices
import CryptoKit
import Foundation
import Observation
import OSLog
import Supabase

/// Anmeldung am Server. Die App funktioniert weiter ohne Konto und ohne Netz;
/// das Anmelden ändert an den lokalen Daten nichts.
@MainActor
@Observable
final class AccountService {
    private(set) var email: String?
    private(set) var isSignedIn = false
    private(set) var isWorking = false
    var errorMessage: String?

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
        logger.error("Anmeldung fehlgeschlagen: \(error.localizedDescription)")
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
#endif
