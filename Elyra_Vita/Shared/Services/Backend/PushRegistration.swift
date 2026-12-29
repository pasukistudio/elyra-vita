import Foundation
import Observation
import OSLog
import Supabase
import UIKit
import UserNotifications

/// Push-Mitteilungen für Haushaltspunkte (#186, Einrichtung: docs/push.md) und
/// Neues auf der Einkaufsliste (`ListNews`).
///
/// Das Gerät meldet sich beim Server an, wenn ein Konto angemeldet ist, es
/// einen Haushalt gibt und der Server Push kennt (Tabelle `push_devices`).
/// Der Server schickt dann „Anna hat Wäsche gemacht (+3)“ und zieht mit
/// Hintergrund-Pushes erledigte Erinnerungen zurück.
@MainActor
@Observable
final class PushRegistration {
    static let shared = PushRegistration()

    /// Ob der Server Push kennt. Vorher bietet die App nichts an.
    private(set) var serverReady = false
    private(set) var hasHousehold = false

    /// Einstellung „Wenn andere etwas erledigen“. Aus heißt: keine sichtbare
    /// Mitteilung mehr; das Zurückziehen von Erinnerungen läuft weiter.
    var completionAlerts: Bool {
        didSet {
            guard completionAlerts != oldValue else { return }
            defaults.set(completionAlerts, forKey: Keys.completionAlerts)
            Task { await uploadIfNeeded() }
        }
    }

    /// Wird in den Einstellungen gezeigt.
    var isOffered: Bool { serverReady && hasHousehold }

    /// Ob es Mitteilungen über Neues auf der Einkaufsliste gibt.
    var offersListNews: Bool { isOffered && ListNews.shared.isAvailable }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var registeredThisLaunch = false
    @ObservationIgnored private let logger = Logger.vita("Push")
    private var client: SupabaseClient { BackendClient.shared }

    enum Keys {
        static let completionAlerts = "push.completionAlerts"
        static let token = "push.token"
        static let uploaded = "push.uploaded"
        static let uploadedAt = "push.uploadedAt"
        static let pendingForget = "push.pendingForget"
        static let asked = "push.permissionAsked"
        static func serverReady(_ user: UUID) -> String { "push.serverReady.\(SyncFormat.key(user))" }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        completionAlerts = defaults.object(forKey: Keys.completionAlerts) as? Bool ?? true
    }

    // MARK: - Nach dem Abgleich

    /// Nach jedem Abgleich: Server prüfen, Gerät anmelden, Kennung hochladen.
    /// Fehler landen nur im Protokoll; der nächste Abgleich versucht es wieder.
    func refresh(hasHousehold: Bool) async {
        guard BackendClient.isConfigured, let user = client.auth.currentSession?.user.id else { return }
        await forgetPendingToken()
        if !serverReady {
            if defaults.bool(forKey: Keys.serverReady(user)) {
                serverReady = true
            } else if let known = try? await serverKnowsPush() {
                serverReady = known
                // Einmal bekannt, bleibt es so (wie bei den Haushaltspunkten).
                if known { defaults.set(true, forKey: Keys.serverReady(user)) }
            }
        }
        self.hasHousehold = hasHousehold
        guard Self.shouldRegister(signedIn: true, serverReady: serverReady, hasHousehold: hasHousehold) else { return }
        // Bei jedem Start einmal: Die Kennung kann sich ändern.
        if !registeredThisLaunch {
            registeredThisLaunch = true
            UIApplication.shared.registerForRemoteNotifications()
        }
        // Vor dem Hochladen: entscheidet, was das Gerät dem Server meldet.
        await ListNews.shared.refresh(user: user)
        await uploadIfNeeded()
    }

    nonisolated static func shouldRegister(signedIn: Bool, serverReady: Bool, hasHousehold: Bool) -> Bool {
        signedIn && serverReady && hasHousehold
    }

    private func serverKnowsPush() async throws -> Bool {
        do {
            _ = try await client.from("push_devices").select("token").limit(1).execute()
            return true
        } catch {
            // Wie bei den Haushaltspunkten: PostgREST nennt die fehlende Tabelle.
            if error.localizedDescription.contains("push_devices") { return false }
            throw error
        }
    }

    // MARK: - Kennung

    /// Von iOS (AppDelegate).
    func didRegister(deviceToken: Data) async {
        defaults.set(Self.hex(deviceToken), forKey: Keys.token)
        await uploadIfNeeded()
    }

    nonisolated static func hex(_ token: Data) -> String {
        token.map { String(format: "%02x", $0) }.joined()
    }

    /// Lädt die Kennung hoch, wenn sie, das Konto oder die Einstellung neu
    /// ist, und sonst einmal am Tag (der Server entfernt Geräte, die sich
    /// 90 Tage nicht gemeldet haben).
    func uploadIfNeeded(now: Date = .now) async {
        guard isOffered, let token = defaults.string(forKey: Keys.token),
              let user = client.auth.currentSession?.user.id else { return }
        let environment = PushEnvironment.current.rawValue
        // Nur ein Server, der sie kennt, bekommt die Arten genannt.
        let features = ListNews.shared.isAvailable ? [ListNews.feature] : []
        let record = Self.uploadRecord(
            user: user, token: token, environment: environment, alerts: completionAlerts, features: features
        )
        guard Self.needsUpload(
            record: record, uploaded: defaults.string(forKey: Keys.uploaded),
            uploadedAt: defaults.object(forKey: Keys.uploadedAt) as? Date, now: now
        ) else { return }
        struct Params: Encodable {
            let device_token: String
            let environment: String
            let completion_alerts: Bool
            /// Ohne Arten fehlt die Angabe ganz: der Aufruf, den jeder Server kennt.
            let features: [String]?
        }
        do {
            try await client.rpc("register_push_device", params: Params(
                device_token: token, environment: environment, completion_alerts: completionAlerts,
                features: features.isEmpty ? nil : features
            )).execute()
            defaults.set(record, forKey: Keys.uploaded)
            defaults.set(now, forKey: Keys.uploadedAt)
            // Diese Kennung gehört jetzt diesem Konto; kein Abmelden mehr nötig.
            if defaults.string(forKey: Keys.pendingForget) == token {
                defaults.removeObject(forKey: Keys.pendingForget)
            }
        } catch {
            logger.error("Gerät nicht angemeldet: \(error.localizedDescription, privacy: .public)")
            // Auf dem Server zurückgebaut: Das Gerät bleibt für die Haushaltspunkte angemeldet.
            if !features.isEmpty, ListNews.isMissing(error) {
                ListNews.shared.serverLostSupport()
                await uploadIfNeeded(now: now)
            }
        }
    }

    nonisolated static func uploadRecord(
        user: UUID, token: String, environment: String, alerts: Bool, features: [String] = []
    ) -> String {
        ([SyncFormat.key(user), token, environment, "\(alerts)"] + features).joined(separator: "|")
    }

    nonisolated static func needsUpload(record: String, uploaded: String?, uploadedAt: Date?, now: Date) -> Bool {
        guard record == uploaded, let uploadedAt else { return true }
        return now.timeIntervalSince(uploadedAt) >= 24 * 60 * 60 || now < uploadedAt
    }

    // MARK: - Abmelden, Konto löschen

    /// Vor dem Abmelden: Das Gerät soll keine Mitteilungen dieses Kontos mehr
    /// bekommen. Ohne Netz wird es beim nächsten Abgleich (oder Start) nachgeholt.
    func prepareSignOut() async {
        if let token = Self.tokenToForget(token: defaults.string(forKey: Keys.token)) {
            defaults.set(token, forKey: Keys.pendingForget)
            await forgetPendingToken()
        }
        forgetLocalState()
    }

    /// Jede bekannte Kennung, nicht nur eine als hochgeladen vermerkte: Ging
    /// die Antwort auf `register_push_device` verloren, steht die Kennung auf
    /// dem Server, aber nicht in `uploaded`. Abmelden schadet nie.
    nonisolated static func tokenToForget(token: String?) -> String? {
        guard let token, !token.isEmpty else { return nil }
        return token
    }

    /// Nach dem Löschen des Kontos: Der Server hat die Kennungen schon entfernt.
    func accountDeleted() {
        forgetLocalState()
    }

    /// Meldet eine Kennung ab, deren Abmelden noch aussteht. Geht auch ohne
    /// Anmeldung: Der Server nimmt die Kennung selbst als Nachweis.
    func forgetPendingToken() async {
        guard BackendClient.isConfigured, let token = defaults.string(forKey: Keys.pendingForget) else { return }
        do {
            try await client.rpc("forget_push_device", params: ["device_token": token]).execute()
            defaults.removeObject(forKey: Keys.pendingForget)
        } catch {
            // Fehlt die Funktion auf dem Server, gibt es dort auch keine Kennung.
            if error.localizedDescription.contains("forget_push_device") {
                defaults.removeObject(forKey: Keys.pendingForget)
            } else {
                logger.error("Gerät nicht abgemeldet: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func forgetLocalState() {
        defaults.removeObject(forKey: Keys.uploaded)
        defaults.removeObject(forKey: Keys.uploadedAt)
        serverReady = false
        hasHousehold = false
        ListNews.shared.forget()
    }

    // MARK: - Erlaubnis

    /// Fragt einmal nach der Erlaubnis für Mitteilungen, sobald es sinnvoll
    /// ist: Der Server kennt Push und es gibt einen Haushalt. Aufgerufen beim
    /// Öffnen der Aufgaben mit einer geteilten Punkteliste und des Einkaufs
    /// mit einer geteilten Einkaufsliste.
    func askPermissionIfSuitable() async {
        guard isOffered, !defaults.bool(forKey: Keys.asked) else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .notDetermined else { return }
        defaults.set(true, forKey: Keys.asked)
        _ = await HabitNotificationService.requestPermission()
    }
}

// MARK: - Umgebung

/// Für welchen Apple-Server die Kennung gilt: Entwicklungs-Builds (aus Xcode)
/// bekommen Kennungen für den Testserver, TestFlight und App Store nicht.
nonisolated enum PushEnvironment: String {
    case sandbox
    case production

    static let current: PushEnvironment = {
        #if targetEnvironment(simulator)
        return .sandbox
        #else
        let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
        return from(provisioningProfile: url.flatMap { try? Data(contentsOf: $0) })
        #endif
    }()

    /// App Store und TestFlight haben kein Profil im Paket: production. Sonst
    /// steht die Umgebung im Profil unter Entitlements > aps-environment.
    static func from(provisioningProfile data: Data?) -> PushEnvironment {
        guard let data,
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound ..< data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                  from: data[start.lowerBound ..< end.upperBound], format: nil
              ) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any],
              let value = entitlements["aps-environment"] as? String
        else { return .production }
        return value == "development" ? .sandbox : .production
    }
}

// MARK: - Inhalt der Pushes

/// Was der Server im Push mitschickt (Schlüssel "vita").
nonisolated enum PushPayload {
    struct Done: Equatable {
        let taskID: UUID
        /// Tag der Runde ("2026-12-19").
        let day: String
    }

    /// Die erledigten Runden aus einem Push; leer, wenn er nicht von hier ist.
    static func done(from userInfo: [AnyHashable: Any]) -> [Done] {
        guard isChores(userInfo), let vita = userInfo["vita"] as? [String: Any],
              let items = vita["done"] as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let task = (item["task"] as? String).flatMap(UUID.init(uuidString:)),
                  let day = item["day"] as? String, PlainDay.isValid(day) else { return nil }
            return Done(taskID: task, day: day)
        }
    }

    static func isChores(_ userInfo: [AnyHashable: Any]) -> Bool {
        kind(userInfo) == "chores"
    }

    /// Art eines Pushes vom Server; nil bei lokalen Mitteilungen.
    static func kind(_ userInfo: [AnyHashable: Any]) -> String? {
        (userInfo["vita"] as? [String: Any])?["kind"] as? String
    }

    /// Haushalt, um den es geht, falls der Server ihn nennt.
    static func household(_ userInfo: [AnyHashable: Any]) -> UUID? {
        ((userInfo["vita"] as? [String: Any])?["household"] as? String).flatMap(UUID.init(uuidString:))
    }

    /// Tab, in dem es Neues gibt; nil bei anderen Pushes und unbekannten Bereichen.
    static func listArea(_ userInfo: [AnyHashable: Any]) -> AppSection? {
        guard kind(userInfo) == ListNews.feature else { return nil }
        switch (userInfo["vita"] as? [String: Any])?["area"] as? String {
        case "shopping": return .shopping
        case "todo": return .tasks
        default: return nil
        }
    }
}
