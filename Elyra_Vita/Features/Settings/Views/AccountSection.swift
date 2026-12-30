import AuthenticationServices
import SwiftData
import SwiftUI

// MARK: - AccountSection

/// Konto in den Einstellungen: anmelden mit Apple oder einem Code per E-Mail,
/// abmelden. Das Konto ist freiwillig.
///
/// Bringt seine Liste selbst mit: Rückfragen und `.task` hängen an der Liste,
/// nicht an einer `Group` aus Abschnitten, sonst landen sie auf jedem Abschnitt
/// (mehrfach gestartete Aufgaben, Dialoge an der falschen Stelle).
struct AccountSection: View {
    /// Hinweis über der Anmeldung, etwa wenn eine Einladung darauf wartet.
    var notice: String?
    @Environment(\.modelContext) private var modelContext
    @State private var account = AccountService()
    @State private var sync = SyncCoordinator.shared
    @State private var email = ""
    @State private var code = ""
    @State private var codeSent = false
    @State private var askAboutSignOut = false
    @State private var confirmingDeletion = false
    @Environment(\.authorizationController) private var authorizationController
    @Environment(\.colorScheme) private var colorScheme

    /// Der Code per E-Mail braucht einen eigenen Mailversand im Server. Bis er
    /// eingerichtet ist, gibt es diese Anmeldung nur in Entwicklungsversionen.
    private static var isEmailSignInEnabled: Bool {
        #if DEBUG
            true
        #else
            false
        #endif
    }

    private var cleanedEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    var body: some View {
        List {
            if let notice, !account.isSignedIn {
                Section { Label(notice, systemImage: "person.2.badge.plus") }
            }
            if !account.isAvailable {
                Section("Konto") {
                    Text("Die Anmeldung ist noch nicht eingerichtet.")
                        .foregroundStyle(.secondary)
                }
            } else if account.isSignedIn {
                signedInSection
                if sync.habitsAvailable { HabitSyncSection(sync: sync) }
                deletionSection
            } else {
                appleSection
                if Self.isEmailSignInEnabled {
                    emailSection
                }
            }

            if let message = account.errorMessage {
                Section {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
        .confirmationDialog(signOutTitle, isPresented: $askAboutSignOut, titleVisibility: .visible) {
            Button("Behalten") {
                Task { await signOut(keepingLocalData: true) }
            }
            Button("Von diesem Gerät löschen", role: .destructive) {
                Task { await signOut(keepingLocalData: false) }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text(signOutMessage)
        }
        .confirmationDialog(
            "Viele Einträge löschen?", isPresented: deletionConfirmation, titleVisibility: .visible
        ) {
            Button("Trotzdem abgleichen", role: .destructive) {
                Task { await sync.sync(context: modelContext, force: true) }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Der Abgleich würde \(sync.pendingDeletions ?? 0) Einträge auf dem Server löschen. Das passiert zum Beispiel, wenn der Speicher dieses Geräts zurückgesetzt wurde.")
        }
        .alert("Konto gelöscht", isPresented: deletionHintShown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(account.deletionHint ?? "")
        }
        .modifier(HabitSyncQuestion(sync: sync, isActive: account.isSignedIn && notice == nil))
        .task { await account.observeSession() }
        .task { await sync.loadLastSync() }
    }

    /// Ob beim Abmelden auch Gewohnheiten vom Gerät gehen.
    private var syncsHabits: Bool {
        sync.habitsAvailable && sync.habitSyncChoice.isOn
    }

    private var signOutTitle: String {
        syncsHabits
            ? "Listen, Rezepte und Gewohnheiten auf diesem Gerät behalten?"
            : "Listen und Rezepte auf diesem Gerät behalten?"
    }

    private var signOutMessage: String {
        syncsHabits
            ? "Einkaufs- und Aufgabenlisten, abgeglichene Rezepte und Gewohnheiten bleiben auf dem Server in deinem Konto. Behältst du sie hier, werden sie nicht in ein anderes Konto übernommen. Löschst du sie hier, gehen Änderungen verloren, die noch nicht abgeglichen sind. Neue Rezepte und Gewohnheiten, die noch nicht abgeglichen sind, bleiben in jedem Fall auf diesem Gerät. Ohne Internetverbindung bleiben alle Gewohnheiten hier."
            : "Einkaufs- und Aufgabenlisten und abgeglichene Rezepte bleiben auf dem Server in deinem Konto. Behältst du sie hier, werden sie nicht in ein anderes Konto übernommen. Löschst du sie hier, gehen Änderungen verloren, die noch nicht abgeglichen sind. Neue Rezepte, die noch nicht abgeglichen sind, bleiben in jedem Fall auf diesem Gerät."
    }

    /// Was mit dem Konto abgeglichen wird.
    private var syncedContentText: String {
        let content = switch (sync.recipesAvailable, syncsHabits) {
        case (true, true): "Einkaufs- und Aufgabenlisten, Rezepte, Rezeptbücher und Gewohnheiten"
        case (true, false): "Einkaufs- und Aufgabenlisten, Rezepte und Rezeptbücher"
        case (false, true): "Einkaufs- und Aufgabenlisten und Gewohnheiten"
        case (false, false): "Einkaufs- und Aufgabenlisten"
        }
        return "\(content) werden mit deinem Konto abgeglichen. Alles andere bleibt auf diesem Gerät."
    }

    private var deletionConfirmation: Binding<Bool> {
        Binding(get: { sync.pendingDeletions != nil }, set: { if !$0 { sync.pendingDeletions = nil } })
    }

    private var deletionHintShown: Binding<Bool> {
        Binding(get: { account.deletionHint != nil }, set: { if !$0 { account.deletionHint = nil } })
    }

    /// Ein frischer Code von Apple; nur damit lässt sich die Anmeldung beenden.
    private func appleCode() async throws -> String {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        let result = try await authorizationController.performRequest(request)
        guard case let .appleID(credential) = result,
              let data = credential.authorizationCode,
              let code = String(data: data, encoding: .utf8)
        else {
            throw ASAuthorizationError(.invalidResponse)
        }
        return code
    }

    private var deletionSection: some View {
        Section {
            Button("Konto löschen", role: .destructive) {
                confirmingDeletion = true
            }
            .disabled(account.isWorking || sync.isHabitSyncLocked)
            .alert("Konto wirklich löschen?", isPresented: $confirmingDeletion) {
                Button("Konto löschen", role: .destructive) {
                    Task { await account.deleteAccount(context: modelContext, appleCode: appleCode) }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Dein Konto und deine Daten auf dem Server werden gelöscht. Das lässt sich nicht rückgängig machen. Mit Apple angemeldet? Dann bestätigst du das noch einmal bei Apple.")
            }
        } footer: {
            Text("Geteilte Listen gehen an die anderen Mitglieder und verschwinden von diesem Gerät. Deine eigenen Listen und alle anderen Daten bleiben hier.")
        }
    }

    private func signOut(keepingLocalData: Bool) async {
        await sync.prepareSignOut(keepingLocalData: keepingLocalData, context: modelContext)
        await account.signOut()
    }

    private var signedInSection: some View {
        Section {
            LabeledContent("Angemeldet", value: account.email ?? "mit Apple")
            Button {
                Task { await sync.sync(context: modelContext) }
            } label: {
                HStack {
                    Text("Jetzt abgleichen")
                    if sync.isSyncing {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(sync.isSyncing)
            if let message = sync.errorMessage {
                Text(message).font(.footnote).foregroundStyle(.red)
            }
            if let message = sync.keptLocalMessage {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            #if DEBUG
                if sync.errorMessage == nil, let report = sync.lastReport {
                    Text("Hochgeladen: \(report.uploaded), empfangen: \(report.received), gelöscht: \(report.deletedOnServer + report.removedLocally)")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            #endif
            if let last = sync.lastSyncAt {
                LabeledContent("Zuletzt abgeglichen") {
                    Text(last, format: .dateTime.day().month().hour().minute())
                }
                .font(.footnote)
            }
            NavigationLink("Haushalt") { HouseholdView() }
            Button("Abmelden", role: .destructive) {
                askAboutSignOut = true
            }
            .disabled(account.isWorking || sync.isHabitSyncLocked)
        } header: {
            Text("Konto")
        } footer: {
            Text(syncedContentText)
        }
    }

    private var appleSection: some View {
        Section {
            SignInWithAppleButton(.signIn) { request in
                account.prepare(request)
            } onCompletion: { result in
                Task { await account.completeAppleSignIn(result) }
            }
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            .frame(height: 44)
        } header: {
            Text("Konto")
        } footer: {
            Text("Ein Konto ist freiwillig. Ohne Konto läuft die App wie bisher.")
        }
    }

    private var emailSection: some View {
        Section("Mit E-Mail") {
            TextField("E-Mail-Adresse", text: $email)
                .textContentType(.emailAddress)
                .autocorrectionDisabled()
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)

            if codeSent {
                TextField("Code aus der E-Mail", text: $code)
                    .textContentType(.oneTimeCode)
                    .keyboardType(.numberPad)
                Button("Anmelden") {
                    Task { await account.verify(code: code, email: cleanedEmail) }
                }
                .disabled(code.isEmpty || account.isWorking)
            }

            Button(codeSent ? "Code erneut senden" : "Code senden") {
                Task { codeSent = await account.sendCode(to: cleanedEmail) }
            }
            .disabled(!cleanedEmail.contains("@") || account.isWorking)
        }
    }
}
