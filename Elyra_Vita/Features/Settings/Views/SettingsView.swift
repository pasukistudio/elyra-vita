import PasukiUI
import StoreKit
import SwiftData
import SwiftUI
import UserNotifications

// MARK: - SettingsView

/// Profil und Einstellungen: Kopf mit Name, darunter Ziele, Darstellung,
/// Erinnerungen, Konto und Haushalt, Verbindungen (Apple Health, Uhr) und Support.
struct SettingsView: View {
    // MARK: - Abhängigkeiten und Zustand

    @Environment(\.modelContext) var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject var proAccess: PasukiStoreKitProService

    let configuration = PasukiSettingsConfiguration(
        appName: "Elyra Vita",
        supportURL: "mailto:support@pasukistudio.de?subject=Elyra%20Vita%20Support",
        privacyURL: "https://pasukistudio.de/datenschutz/",
        eulaURL: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/",
        projectURL: "https://github.com/pasukistudio/elyra-vita",
        issuesURL: "https://github.com/pasukistudio/elyra-vita/issues",
        customColorProMessage: "Eigene Farben sind Bestandteil von Elyra Vita Pro."
    )

    @State var draftName = ""
    /// Der Name, wie er zuletzt geladen oder gespeichert wurde. Weicht der
    /// Entwurf davon ab, tippt jemand gerade: dann wird er nicht überschrieben.
    @State private var loadedName = ""
    @State private var saveErrorMessage: String?
    @State var storeErrorMessage: String?
    @State var isProcessingStoreAction = false
    @State var reminderState: ReminderPermissionState = .unknown
    @State var healthState: HealthConnectionState = .unavailable
    @State var waterFavorites = WaterFavorites.load()
    /// Push für Haushaltspunkte; die Einstellung erscheint erst, wenn es sie gibt.
    @State var push = PushRegistration.shared

    // MARK: - Persistierte Profile

    @Query(
        sort: \UserSettings.updatedAt,
        order: .reverse
    )
    var profiles: [UserSettings]

    // MARK: - Ansicht

    var body: some View {
        List {
            Group {
                profileHeader
                goalsSection
                appearanceSection
                remindersSection
                healthSection
                watchSection
                accountSection
                proSection
                PasukiSupportSection(supportURL: url(configuration.supportURL))
                PasukiLegalSection(
                    privacyURL: url(configuration.privacyURL),
                    eulaURL: url(configuration.eulaURL)
                )
                dataSourcesSection
                PasukiAboutSection(
                    appName: configuration.appName,
                    appVersion: appVersion,
                    projectURL: url(configuration.projectURL),
                    issuesURL: url(configuration.issuesURL)
                )
            }
            .listRowBackground(VitaPalette.card)
        }
        .vitaList()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Profil")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            createProfileIfNeeded()
            await refreshPermissions()
        }
        .onChange(of: scenePhase) { _, phase in
            // Nach einem Abstecher in die iPhone-Einstellungen neu prüfen.
            if phase == .active {
                Task { await refreshPermissions() }
            } else if phase == .background {
                // Ein Name ohne Return geht auch beim Wechsel in eine andere App nicht verloren.
                saveName()
            }
        }
        .onAppear {
            waterFavorites = WaterFavorites.load()
        }
        .onChange(
            of: profiles.first?.updatedAt,
            initial: true
        ) {
            loadDraftName()
        }
        .onDisappear {
            saveName()
        }
        .vitaMessageAlert("Einstellungen konnten nicht gespeichert werden", message: $saveErrorMessage, fallback: "Unbekannter Fehler")
        .vitaMessageAlert("Pro konnte nicht aktiviert werden", message: $storeErrorMessage, fallback: "Unbekannter StoreKit-Fehler")
    }

    // MARK: - Berechtigungen

    func refreshPermissions() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        reminderState = ReminderPermissionState(settings.authorizationStatus)
        healthState = HealthKitService.shared.connectionState()
    }

    // MARK: - StoreKit-Aktionen

    func purchase(_ product: Product) async {
        isProcessingStoreAction = true
        defer { isProcessingStoreAction = false }

        do {
            _ = try await proAccess.purchase(product)
        } catch {
            storeErrorMessage = error.localizedDescription
        }
    }

    func restorePurchases() async {
        isProcessingStoreAction = true
        defer { isProcessingStoreAction = false }

        do {
            try await proAccess.restorePurchases()
        } catch {
            storeErrorMessage = error.localizedDescription
        }
    }

    var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"
        return "\(version) (Build \(build))"
    }

    // MARK: - URL-Hilfen

    func url(_ string: String) -> URL? {
        URL(string: string)
    }

    // MARK: - Namensverwaltung

    private func loadDraftName() {
        guard let profile = profiles.first else {
            return
        }
        // Eine andere Einstellung hat das Profil gespeichert, während der Name
        // noch ungespeichert im Feld steht: die Eingabe bleibt.
        guard draftName == loadedName else { return }

        draftName = profile.name
        loadedName = profile.name
    }

    func saveName() {
        guard let profile = profiles.first else {
            return
        }

        let cleanedName = draftName
            .trimmingCharacters(
                in: .whitespacesAndNewlines
            )

        guard profile.name != cleanedName else {
            loadedName = draftName
            return
        }

        profile.name = cleanedName
        profile.markUpdated()

        saveSettings()
        draftName = cleanedName
        loadedName = cleanedName
    }

    // MARK: - SwiftData

    private func createProfileIfNeeded() {
        guard profiles.isEmpty else {
            return
        }

        let profile = UserSettings()
        modelContext.insert(profile)

        saveSettings()
    }

    func saveSettings() {
        guard modelContext.hasChanges else {
            return
        }

        PersistenceErrorReporter.save(modelContext, operation: "UserSettings speichern") { _ in
            saveErrorMessage = "Die Einstellungen konnten nicht gespeichert werden."
        }
    }
}
