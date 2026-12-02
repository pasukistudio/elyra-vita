#if DEBUG
import Foundation
import Supabase

/// Verbindung zum Supabase-Projekt von Elyra Vita. Der veröffentlichbare
/// Schlüssel darf in der App stehen; den Schutz übernehmen die Zugriffsregeln
/// in der Datenbank. Ein geheimer Schlüssel gehört nie hierher.
enum BackendClient {
    static let projectURL = URL(string: "https://mvzpwfnyajhmfdiyzlrm.supabase.co")!

    /// "sb_publishable_…" aus Supabase > Project Settings > API Keys. Solange
    /// er leer ist, bleibt die Anmeldung ausgeschaltet.
    static let publishableKey = ""

    static var isConfigured: Bool {
        !publishableKey.isEmpty
    }

    static let shared = SupabaseClient(
        supabaseURL: projectURL,
        supabaseKey: publishableKey.isEmpty ? "not-configured" : publishableKey
    )
}
#endif
