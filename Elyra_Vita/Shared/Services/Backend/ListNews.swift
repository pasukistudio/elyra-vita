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

    /// Die Einkaufsliste, die gerade auf dem Bildschirm ist.
    @ObservationIgnored private(set) var visibleList: UUID?
    /// Haushalte, deren ganzer Einkauf damit zu sehen ist; für sie kommt kein Banner.
    @ObservationIgnored private(set) var fullyVisibleHouseholds: Set<UUID> = []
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
        /// Je geteilter Einkaufsliste die offenen Artikel, die schon zu sehen waren.
        static let seenItems = "listNews.seenItems"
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
        defaults.removeObject(forKey: Keys.seenItems)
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

    /// Eine Einkaufsliste erscheint oder verschwindet (nil). Jedes Erscheinen
    /// und jeder Wechsel der Liste ist ein neuer Besuch.
    func setVisible(list: UUID?, fullyVisibleHouseholds households: Set<UUID> = [], now: Date = .now) {
        fullyVisibleHouseholds = households
        guard list != visibleList else { return }
        visibleList = list
        if list != nil { visibleSince = now }
    }

    /// Merkt die offenen Artikel der gezeigten Liste und liefert die Haushalte,
    /// deren Neues jetzt ganz gesehen ist.
    func see(list: UUID, openItems: [UUID: Set<UUID>], sharedWith households: [UUID: UUID]) -> Set<UUID> {
        // Nur Listen, die es noch gibt.
        var seen = seenItems.filter { openItems[$0.key] != nil }
        if households[list] != nil { seen[list] = openItems[list] ?? [] }
        if seen != seenItems { seenItems = seen }
        return Self.seenHouseholds(showing: list, openItems: openItems, seen: seen, sharedWith: households)
    }

    /// Selbst Hinzugefügtes ist nichts Neues, auch auf einer Liste, die gerade
    /// nicht zu sehen ist (Zutaten aus einem Rezept).
    func addedHere(_ item: UUID, to list: UUID) {
        seenItems[list, default: []].insert(item)
    }

    private var seenItems: [UUID: Set<UUID>] {
        get {
            (defaults.dictionary(forKey: Keys.seenItems) as? [String: [String]] ?? [:])
                .reduce(into: [:]) { result, entry in
                    guard let id = UUID(uuidString: entry.key) else { return }
                    result[id] = Set(entry.value.compactMap(UUID.init(uuidString:)))
                }
        }
        set {
            defaults.set(
                Dictionary(uniqueKeysWithValues: newValue.map { ($0.key.uuidString, $0.value.map(\.uuidString).sorted()) }),
                forKey: Keys.seenItems
            )
        }
    }

    /// Der Server zählt Neues je Haushalt, nicht je Liste. Steht auf einer
    /// anderen Liste desselben Haushalts noch Ungesehenes, wird deshalb nichts
    /// gemeldet, sonst ginge es unter.
    nonisolated static func seenHouseholds(
        showing list: UUID, openItems: [UUID: Set<UUID>], seen: [UUID: Set<UUID>], sharedWith households: [UUID: UUID]
    ) -> Set<UUID> {
        guard let household = households[list] else { return [] }
        let hasUnseen = openItems.contains { other, items in
            other != list && households[other] == household && !items.subtracting(seen[other] ?? []).isEmpty
        }
        return hasUnseen ? [] : [household]
    }

    /// Haushalte, deren einzige geteilte Einkaufsliste gezeigt wird. Bei
    /// mehreren könnte das Neue auf einer anderen stehen: Dann kommt das Banner.
    nonisolated static func fullyVisible(
        showing list: UUID?, lists: some Collection<UUID>, sharedWith households: [UUID: UUID]
    ) -> Set<UUID> {
        guard let list, let household = households[list] else { return [] }
        return lists.contains { $0 != list && households[$0] == household } ? [] : [household]
    }

    /// Ob dieser Abgleich dem Server als „gesehen“ gemeldet wird. Je Besuch
    /// einmal mit einem Stand von jetzt, danach nur, wenn etwas Neues kam:
    /// Der Abgleich läuft im Einkauf alle 45 Sekunden, das wäre sonst jedes Mal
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

    /// Nach dem Erscheinen und nach jedem Abgleich. `households`: Haushalte,
    /// deren Neues ganz zu sehen war (`see`).
    func shoppingShown(households: Set<UUID>, syncedAt: Date?, receivedNews: Bool, now: Date = .now) async {
        guard visibleList != nil, isAvailable, !households.isEmpty, Self.shouldMark(
            visibleSince: visibleSince, syncedAt: syncedAt, markedSync: markedSync, receivedNews: receivedNews
        ), let syncedAt else { return }
        let previous = markedSync
        markedSync = syncedAt
        await Self.removeDelivered(for: households)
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

    /// Wer das Neue gesehen hat, braucht die Mitteilung darüber nicht mehr.
    private static func removeDelivered(
        for households: Set<UUID>, center: UNUserNotificationCenter = .current()
    ) async {
        let identifiers = await center.deliveredNotifications()
            .filter { HabitNotificationResponder.isAlreadyVisible(userInfo: $0.request.content.userInfo, households: households) }
            .map(\.request.identifier)
        guard !identifiers.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }
}

// MARK: - ListNewsVisibilityModifier

/// Merkt, welche Einkaufsliste zu sehen ist, und meldet es nach dem Abgleich.
struct ListNewsVisibilityModifier: ViewModifier {
    /// Der Einkauf ist der gewählte Tab.
    let isSelected: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: ShoppingList.pageOrder) private var lists: [ShoppingList]
    @Query private var items: [ShoppingListItem]
    @AppStorage(ListSelection.shoppingKey) private var storedSelection = ""

    private struct Snapshot: Equatable {
        /// Die gezeigte Liste; nil, solange der Einkauf nicht zu sehen ist.
        let list: UUID?
        /// Offene Artikel je Liste.
        let openItems: [UUID: Set<UUID>]
        let households: [UUID: UUID]
        let syncedAt: Date?
        let isAvailable: Bool
    }

    func body(content: Content) -> some View {
        // Das Kontrollzentrum beendet den Besuch nicht.
        let shown = isSelected && scenePhase != .background
            ? ListSelection.current(lists, stored: storedSelection, id: \.id)?.id : nil
        let state = Snapshot(
            list: shown,
            openItems: shown == nil ? [:] : openItems,
            households: SyncCoordinator.shared.listHouseholds,
            syncedAt: SyncCoordinator.shared.lastSyncAt,
            isAvailable: ListNews.shared.isAvailable
        )
        content.onChange(of: state, initial: true) { _, state in
            ListNews.shared.setVisible(list: state.list, fullyVisibleHouseholds: ListNews.fullyVisible(
                showing: state.list, lists: state.openItems.keys, sharedWith: state.households
            ))
            guard let list = state.list else { return }
            let households = ListNews.shared.see(
                list: list, openItems: state.openItems, sharedWith: state.households
            )
            guard state.isAvailable else { return }
            let receivedNews = (SyncCoordinator.shared.lastReport?.received ?? 0) > 0
            Task {
                await ListNews.shared.shoppingShown(
                    households: households, syncedAt: state.syncedAt, receivedNews: receivedNews
                )
            }
        }
    }

    private var openItems: [UUID: Set<UUID>] {
        let open = Dictionary(grouping: items.filter { !$0.isCompleted }, by: \.listID)
        return Dictionary(
            lists.filter { !$0.isArchived }.map { ($0.id, Set(open[$0.id, default: []].map(\.id))) },
            uniquingKeysWith: { first, _ in first }
        )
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
