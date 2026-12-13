import Foundation
import Supabase

/// Verbindung zum Supabase-Projekt von Elyra Vita. Der veröffentlichbare
/// Schlüssel darf in der App stehen; den Schutz übernehmen die Zugriffsregeln
/// in der Datenbank. Ein geheimer Schlüssel gehört nie hierher.
enum BackendClient {
    static let projectURL = URL(string: "https://mvzpwfnyajhmfdiyzlrm.supabase.co")!

    /// "sb_publishable_…" aus Supabase > Project Settings > API Keys. Ist
    /// er leer, bleibt die Anmeldung ausgeschaltet.
    static let publishableKey = "sb_publishable_Z_eXJQCGYwfLfzWB-PXX4g_LgOcDlIP"

    static var isConfigured: Bool {
        !publishableKey.isEmpty
    }

    /// Ob gerade ein Konto angemeldet ist (aus der gespeicherten Sitzung).
    static var isSignedIn: Bool {
        shared.auth.currentUser != nil
    }

    static let shared = SupabaseClient(
        supabaseURL: projectURL,
        supabaseKey: publishableKey.isEmpty ? "not-configured" : publishableKey
    )
}
