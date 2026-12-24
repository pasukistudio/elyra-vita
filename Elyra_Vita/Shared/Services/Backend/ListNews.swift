import Foundation
import Observation
import OSLog
import Supabase
import SwiftData
import SwiftUI
import UserNotifications

/// Mitteilung „Anna hat etwas auf die Einkaufsliste gesetzt“ (#244, docs/push.md).
///
/// Der Server bündelt und sendet. Die App sagt ihm, dass dieses Gerät die Art
/// versteht (`PushRegistration`), ob die Person sie möchte und wann sie den
/// Einkauf zuletzt gesehen hat. Kennt der Server das noch nicht, geschieht
/// nichts und der Schalter bleibt verborgen.
@MainActor
@Observable
final class ListNews {
    static let shared = ListNews()

    /// So heißt die Art in `push_devices.features` und im Push ("vita.kind").
    nonisolated static let feature = "list_news"

    /// Ob der Server diese Mitteilungen kennt.
    private(set) var isAvailable = false
    /// Einstellung der Person, gilt auf allen ihren Geräten.
    private(set) var isEnabled = true

    /// Ob der Einkauf gerade auf dem Bildschirm ist; dann kommt kein Banner.
    @ObservationIgnored private(set) var isShoppingVisible = false
    /// Seit wann, und mit welchem Abgleich das zuletzt gemeldet wurde.
    @ObservationIgnored private var visibleSince = Date.distantPast
    @ObservationIgnored private var markedSync: Date?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var user: UUID?
    @ObservationIgnored private var nextLoadAt = Date.distantPast
    /// Zählt Änderungen der Einstellung, damit eine ältere Antwort keine neuere überschreibt.
    @ObservationIgnored private var changes = 0
    @ObservationIgnored private let logger = Logger.vita("ListNews")
    private var client: SupabaseClient { BackendClient.shared }

    enum Keys {
        static func available(_ user: UUID) -> String { "listNews.available.\(SyncFormat.key(user))" }
        static func enabled(_ user: UUID) -> String { "listNews.enabled.\(SyncFormat.key(user))" }
    }

    /// So oft fragt die App nach Einstellung und Fähigkeit, solange sie läuft.
    nonisolated static let reloadInterval: TimeInterval = 6 * 60 * 60

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - Fähigkeit und Einstellung

    /// Nach dem Abgleich: einmal je Start und danach selten nachfragen.
    func refresh(user: UUID, now: Date = .now) async {
        if self.user != user { restore(user: user) }
        guard now >= nextLoadAt else { return }
        await load(user: user)
        // Auch nach einem Fehler nicht bei jedem Abgleich wieder.
        nextLoadAt = now + (isAvailable ? Self.reloadInterval : Self.reloadInterval / 6)
    }

    /// Letzter bekannter Stand dieses Kontos, damit der Schalter nicht springt.
    func restore(user: UUID) {
        self.user = user
        isAvailable = defaults.bool(forKey: Keys.available(user))
        isEnabled = defaults.object(forKey: Keys.enabled(user)) as? Bool ?? true
        nextLoadAt = .distantPast
        markedSync = nil
    }

    private func load(user: UUID) async {
        struct Row: Decodable { let enabled: Bool }
        let before = changes
        do {
            let rows: [Row] = try await client.from("push_preferences")
                .select("enabled").eq("area", value: "shopping").limit(1).execute().value
            guard self.user == user else { return }
            store(available: true)
            // Ohne Zeile gilt: an.
            if before == changes { store(enabled: rows.first?.enabled ?? true) }
        } catch {
            guard self.user == user else { return }
            if Self.isMissing(error) {
                store(available: false)
            } else {
                logger.error("Einstellung nicht geladen: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Schaltet sofort um und nimmt es zurück, wenn der Server es nicht annimmt (`false`).
    func setEnabled(_ enabled: Bool) async -> Bool {
        guard enabled != isEnabled else { return true }
        struct Params: Encodable { let area: String; let enabled: Bool }
        changes += 1
        let change = changes
        store(enabled: enabled)
        do {
            try await client.rpc("set_push_preference", params: Params(area: "shopping", enabled: enabled)).execute()
            return true
        } catch {
            logger.error("Einstellung nicht gespeichert: \(error.localizedDescription, privacy: .public)")
            if change == changes { store(enabled: !enabled) }
            return false
        }
    }

    private func store(available: Bool) {
        isAvailable = available
        if let user { defaults.set(available, forKey: Keys.available(user)) }
    }

    private func store(enabled: Bool) {
        isEnabled = enabled
        if let user { defaults.set(enabled, forKey: Keys.enabled(user)) }
    }

    /// Der Server kennt die Anmeldung mit `features` nicht (mehr).
    func serverLostSupport() {
        store(available: false)
    }

    /// Nach dem Abmelden.
    func forget() {
        user = nil
        isAvailable = false
        isEnabled = true
        markedSync = nil
        nextLoadAt = .distantPast
        changes += 1
    }

    /// Fehlende Tabelle oder Funktion: PostgREST meldet sie mit eigenem Code.
    nonisolated static func isMissing(_ error: Error) -> Bool {
        if let error = error as? PostgrestError, let code = error.code {
            return ["PGRST202", "PGRST205", "42P01", "42883"].contains(code)
        }
        return false
    }

    // MARK: - Ansehen

    /// Der Einkauf erscheint oder verschwindet. Jedes Erscheinen ist ein neuer Besuch.
    func setShoppingVisible(_ visible: Bool, now: Date = .now) {
        guard visible != isShoppingVisible else { return }
        isShoppingVisible = visible
        if visible { visibleSince = now }
    }

    /// Ob dieser Abgleich dem Server als „gesehen“ gemeldet wird. Je Besuch
    /// einmal mit einem Stand von jetzt, danach nur, wenn etwas Neues kam:
    /// Der Abgleich läuft in Planen alle 45 Sekunden, das wäre sonst jedes Mal
    /// eine Anfrage mehr.
    nonisolated static func shouldMark(
        visibleSince: Date, syncedAt: Date?, markedSync: Date?, receivedNews: Bool
    ) -> Bool {
        guard let syncedAt, syncedAt != markedSync else { return false }
        // Zu alter Stand: Beim Öffnen läuft gleich ein neuer Abgleich.
        guard syncedAt >= visibleSince - 60 else { return false }
        guard let markedSync, markedSync >= visibleSince else { return true }
        return receivedNews
    }

    /// Nach dem Erscheinen und nach jedem Abgleich. `households`: Haushalte, in
    /// denen es geteilte Einkaufslisten gibt.
    func shoppingShown(households: Set<UUID>, syncedAt: Date?, receivedNews: Bool, now: Date = .now) async {
        guard isShoppingVisible, isAvailable, !households.isEmpty, Self.shouldMark(
            visibleSince: visibleSince, syncedAt: syncedAt, markedSync: markedSync, receivedNews: receivedNews
        ), let syncedAt else { return }
        let previous = markedSync
        markedSync = syncedAt
        await Self.removeDelivered()
        struct Params: Encodable { let household: UUID; let area: String; let seconds_ago: Int }
        let age = max(0, Int(now.timeIntervalSince(syncedAt).rounded(.up)))
        do {
            for household in households {
                try await client.rpc("mark_list_seen", params: Params(
                    household: household, area: "shopping", seconds_ago: age
                )).execute()
            }
        } catch {
            // Der nächste Abgleich versucht es wieder.
            if markedSync == syncedAt { markedSync = previous }
            logger.error("Ansehen nicht gemeldet: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Haushalte, mit denen die gezeigten Einkaufslisten geteilt sind.
    nonisolated static func households(of lists: [UUID], sharedWith households: [UUID: UUID]) -> Set<UUID> {
        Set(lists.compactMap { households[$0] })
    }

    /// Wer den Einkauf ansieht, braucht die Mitteilung darüber nicht mehr.
    private static func removeDelivered(center: UNUserNotificationCenter = .current()) async {
        let identifiers = await center.deliveredNotifications()
            .filter { PushPayload.listArea($0.request.content.userInfo) == .shopping }
            .map(\.request.identifier)
        guard !identifiers.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }
}

// MARK: - ListNewsVisibilityModifier

/// Merkt, wann der Einkauf zu sehen ist, und meldet es nach dem Abgleich.
struct ListNewsVisibilityModifier: ViewModifier {
    /// Planen > Einkauf ist die gewählte Seite.
    let isSelected: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Query private var lists: [ShoppingList]

    private struct Snapshot: Equatable {
        let isVisible: Bool
        let syncedAt: Date?
        let isAvailable: Bool
    }

    func body(content: Content) -> some View {
        let state = Snapshot(
            // Das Kontrollzentrum beendet den Besuch nicht.
            isVisible: isSelected && scenePhase != .background,
            syncedAt: SyncCoordinator.shared.lastSyncAt,
            isAvailable: ListNews.shared.isAvailable
        )
        content.onChange(of: state, initial: true) { _, state in
            ListNews.shared.setShoppingVisible(state.isVisible)
            guard state.isVisible, state.isAvailable else { return }
            let households = ListNews.households(
                of: lists.filter { !$0.isArchived }.map(\.id),
                sharedWith: SyncCoordinator.shared.listHouseholds
            )
            let receivedNews = (SyncCoordinator.shared.lastReport?.received ?? 0) > 0
            Task {
                await ListNews.shared.shoppingShown(
                    households: households, syncedAt: state.syncedAt, receivedNews: receivedNews
                )
            }
        }
    }
}

// MARK: - ListNewsToggle

/// Schalter in den Einstellungen und beim Haushalt. Nur zeigen, wenn
/// `PushRegistration.offersListNews`.
struct ListNewsToggle: View {
    static let footer = "Setzt jemand im Haushalt etwas auf eine geteilte Einkaufsliste, bekommst du eine gesammelte Mitteilung und danach eine Weile keine weitere. Die Einstellung gilt für alle deine Geräte."

    /// Nach einer Frage nach der Erlaubnis.
    var onPermissionAsked: () async -> Void = {}
    @State private var news = ListNews.shared
    @State private var errorMessage: String?

    var body: some View {
        Toggle(isOn: Binding(get: { news.isEnabled }, set: { isOn in Task { await change(to: isOn) } })) {
            SettingsRowLabel(title: "Neues auf der Einkaufsliste", systemImage: "cart.fill", color: VitaPalette.shopping)
        }
        .accessibilityIdentifier("settings.reminders.listNews")
        .vitaMessageAlert("Einstellung nicht gespeichert", message: $errorMessage)
    }

    private func change(to isOn: Bool) async {
        guard await news.setEnabled(isOn) else {
            errorMessage = "Bitte prüfe deine Internetverbindung und versuche es noch einmal."
            return
        }
        guard isOn else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .notDetermined else { return }
        _ = await HabitNotificationService.requestPermission()
        await onPermissionAsked()
    }
}
