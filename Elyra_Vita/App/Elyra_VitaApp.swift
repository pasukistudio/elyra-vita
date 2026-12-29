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
    /// Geräte-Kennung und Pushes für die Haushaltspunkte.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    // MARK: - Initialisierung

    init() {
        HabitNotificationResponder.install()
        TodoListLayout.adoptFormerOrder()
        _proAccess = StateObject(
            wrappedValue: PasukiStoreKitProService(
                configuration: Self.proConfiguration
            )
        )
        // Sitzung zur Uhr und Speicher sofort, noch vor jeder Oberfläche: Weckt die
        // Uhr das iPhone im Hintergrund, wird nie eine Szene gebaut.
        if case let .success(container) = containerResult, !HealthKitService.isDisabledForCurrentProcess {
            // Vor allem anderen, was Abschlüsse liest oder schreibt (#27).
            HabitCompletionMigration.runIfNeeded(container: container)
            WatchSync.shared.start(container: container)
            SyncCoordinator.shared.start(container: container)
            // Health-Beobachtungen gelten nur im laufenden Prozess und müssen
            // bei jedem Start sofort stehen, auch wenn HealthKit die App weckt.
            HabitHealthBackgroundDelivery.shared.start(context: container.mainContext)
        }
        #if DEBUG
        ChoreDemo.seedIfRequested(containerResult)
        HabitPauseDemo.seedIfRequested(containerResult)
        HabitDemo.seedIfRequested(containerResult)
        TodayDemo.seedIfRequested(containerResult)
        TodoListDemo.seedIfRequested(containerResult)
        RecipeDemo.seedIfRequested(containerResult)
        AnalysisHealthDemo.seedIfRequested(containerResult)
        #endif
    }

    // MARK: - Gemeinsamer ModelContainer

    /// Der zentrale SwiftData-Container der App oder der Grund, warum er fehlt.
    private let containerResult = AppModelContainer.sharedResult

    // MARK: - App-Szene

    var body: some Scene {
        WindowGroup {
            switch containerResult {
            case let .success(container):
                ContentView()
                    .environment(\.locale, Locale(identifier: "de_DE"))
                    .environmentObject(proAccess)
                    // Wischen in Listen und Formularen schließt die Tastatur.
                    .scrollDismissesKeyboard(.interactively)
                    .onAppear { KeyboardDismissal.install() }
                    .syncsWithWatch()
                    .modifier(AutoSyncModifier())
                    .task {
                        await proAccess.refresh()
                    }
                    // Macht den Container fuer alle untergeordneten Views verfuegbar.
                    .modelContainer(container)
            case let .failure(error):
                DatabaseErrorView(message: error.localizedDescription)
            }
        }
    }
}
