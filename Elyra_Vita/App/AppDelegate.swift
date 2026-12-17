import OSLog
import UIKit

/// Nimmt von iOS die Geräte-Kennung für Push und die Pushes selbst entgegen.
final class AppDelegate: NSObject, UIApplicationDelegate {
    private let logger = Logger.vita("Push")

    /// Ein Abmelden ohne Netz holt der nächste Start nach, auch ohne Konto.
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        Task { await PushRegistration.shared.forgetPendingToken() }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { await PushRegistration.shared.didRegister(deviceToken: deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        logger.error("Keine Kennung für Push: \(error.localizedDescription, privacy: .public)")
    }

    /// Jemand hat im Haushalt etwas erledigt (sichtbarer oder Hintergrund-Push):
    /// Erinnerungen dazu zurückziehen und abgleichen, damit neu geplant wird.
    /// iOS lässt dafür etwa 30 Sekunden. `userInfo` wird gleich hier gelesen, und
    /// der Abschluss-Block läuft wie bei den Mitteilungen auf dem Hauptthread.
    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        let done = PushPayload.done(from: userInfo)
        guard !done.isEmpty else { return completionHandler(.noData) }
        Task { @MainActor in
            await ChoreReminders.retract(done)
            await SyncCoordinator.shared.syncSoon()
            completionHandler(.newData)
        }
    }
}
