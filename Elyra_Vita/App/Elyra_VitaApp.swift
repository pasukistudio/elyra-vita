import PasukiUI
import SwiftData
import SwiftUI

// MARK: - Elyra_VitaApp

/// Einstiegspunkt der App und Besitzer des gemeinsamen SwiftData-Containers.
@main
struct Elyra_VitaApp: App {
    // MARK: - StoreKit / Pro

    /// Produktzuordnung der App. Die ID muss in App Store Connect exakt
    /// dieselbe Schreibweise verwenden.
    private static let proConfiguration = PasukiProProductConfiguration(
        featureByProductIdentifier: [
            "de.pasukistudio.elyra-vita.pro": .customAccentColor,
        ]
    )

    @StateObject private var proAccess: PasukiStoreKitProService

    // MARK: - Initialisierung

    init() {
        HabitNotificationResponder.install()
        _proAccess = StateObject(
            wrappedValue: PasukiStoreKitProService(
                configuration: Self.proConfiguration
            )
        )
    }

    // MARK: - Gemeinsamer ModelContainer

    /// Der zentrale SwiftData-Container der App.
    /// Er kennt alle Modelle und verwaltet den dauerhaften Speicher.
    var sharedModelContainer: ModelContainer = {
        do {
            return try AppModelContainer.make()
        } catch {
            // Ohne Container kann die App nicht mit SwiftData arbeiten.
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()

    // MARK: - App-Szene

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(\.locale, Locale(identifier: "de_DE"))
                .environmentObject(proAccess)
                // Wischen in Listen und Formularen schließt die Tastatur.
                .scrollDismissesKeyboard(.interactively)
                .onAppear { KeyboardDismissal.install() }
                .syncsWithWatch()
                .task {
                    await proAccess.refresh()
                }
        }
        // Macht den Container fuer alle untergeordneten Views verfuegbar.
        .modelContainer(sharedModelContainer)
    }
}
