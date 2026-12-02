// Noch nicht veröffentlicht: gibt es nur im Debug-Build.
#if DEBUG
import AuthenticationServices
import SwiftUI

// MARK: - AccountSection

/// Konto in den Einstellungen: anmelden mit Apple oder einem Code per E-Mail,
/// abmelden. Das Konto ist freiwillig.
struct AccountSection: View {
    @State private var account = AccountService()
    @State private var email = ""
    @State private var code = ""
    @State private var codeSent = false
    @Environment(\.colorScheme) private var colorScheme

    private var cleanedEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    var body: some View {
        Group {
            if !account.isAvailable {
                Section("Konto") {
                    Text("Die Anmeldung ist noch nicht eingerichtet.")
                        .foregroundStyle(.secondary)
                }
            } else if account.isSignedIn {
                signedInSection
            } else {
                appleSection
                emailSection
            }

            if let message = account.errorMessage {
                Section {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
        .task { await account.observeSession() }
    }

    private var signedInSection: some View {
        Section {
            LabeledContent("Angemeldet", value: account.email ?? "mit Apple")
            Button("Abmelden", role: .destructive) {
                Task { await account.signOut() }
            }
            .disabled(account.isWorking)
        } header: {
            Text("Konto")
        } footer: {
            Text("Deine Daten bleiben auf diesem Gerät. Der Abgleich zwischen Geräten kommt später.")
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
#endif
