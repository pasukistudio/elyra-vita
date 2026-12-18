import Supabase
import SwiftUI

/// Öffnet sich über einen Einladungslink. Angemeldet: der Haushalt mit der
/// Rückfrage „Haushalt beitreten?“. Abgemeldet: erst die Anmeldung; der Code
/// bleibt so lange nur in diesem Blatt, nicht auf dem Gerät gespeichert.
struct InvitationJoinView: View {
    let code: String
    @Environment(\.dismiss) private var dismiss
    @State private var isSignedIn: Bool?
    /// Nach Beitreten oder Abbrechen fragt die Ansicht nicht noch einmal.
    @State private var handled = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Haushalt")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Fertig") { dismiss() }
                    }
                }
        }
        .task { await observeSession() }
    }

    @ViewBuilder private var content: some View {
        if !BackendClient.isConfigured {
            ContentUnavailableView(
                "Einladungen gehen hier nicht",
                systemImage: "person.2.slash",
                description: Text("In dieser Version ist die Anmeldung nicht eingerichtet.")
            )
        } else if let isSignedIn {
            if isSignedIn {
                HouseholdView(linkCode: handled ? nil : code, onLinkHandled: { handled = true })
            } else {
                AccountSection(notice: "Du wurdest in einen Haushalt eingeladen. Melde dich an, danach kannst du beitreten.")
                    .vitaList()
            }
        } else {
            ProgressView()
        }
    }

    /// Folgt der Anmeldung, damit nach dem Anmelden gleich die Rückfrage kommt.
    private func observeSession() async {
        guard BackendClient.isConfigured else { return }
        let auth = BackendClient.shared.auth
        isSignedIn = auth.currentSession != nil
        for await _ in auth.authStateChanges {
            isSignedIn = auth.currentSession != nil
        }
    }
}

/// Ein Einladungscode, der als Blatt gezeigt wird.
struct InvitationRequest: Identifiable, Equatable {
    let code: String
    var id: String { code }
}
