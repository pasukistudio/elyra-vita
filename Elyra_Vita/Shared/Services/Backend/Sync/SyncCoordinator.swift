import Foundation
import Network
import Observation
import OSLog
import SwiftData
import SwiftUI
import Supabase

/// Startet den Abgleich für das angemeldete Konto und merkt sich das Ergebnis
/// für die Anzeige.
@MainActor
@Observable
final class SyncCoordinator {
    /// Gemeinsamer Abgleich der App: Start, Zurückkehren, Änderungen und die Einstellungen nutzen denselben.
    static let shared = SyncCoordinator()

    private(set) var isSyncing = false
    private(set) var lastReport: SyncReport?
    private(set) var lastSyncAt: Date?
    /// Wie viele Vorgänge den Abgleich gerade anhalten; sie dürfen sich überschneiden.
    private var pauses = 0
    private var isPaused: Bool { pauses > 0 }
    /// IDs der Listen, die mit einem Haushalt geteilt sind (nach dem letzten Abgleich).
    private(set) var sharedListIDs: Set<UUID> = []
    /// Zu welchem Haushalt eine geteilte Liste gehört.
    private(set) var listHouseholds: [UUID: UUID] = [:]
    /// Ob der Server die Haushaltspunkte kennt. Vorher bleiben sie in der App verborgen.
    private(set) var pointsAvailable = false
    /// Ob der Server mehrere Wochentage je Aufgabe kennt. Vorher bietet der
    /// Editor wie bisher nur einen Tag an.
    private(set) var multipleWeekdaysAvailable = false
    /// Ob der Server Aufgaben „x-mal pro Woche/Monat“ kennt. Vorher bietet der
    /// Editor sie nicht an.
    private(set) var timesPerPeriodAvailable = false
    /// Ob der Server das Auslassen einer Runde kennt. Vorher bietet die App es nicht an.
    private(set) var skippingAvailable = false
    /// Ob der Server Aufgaben „bei Bedarf“ kennt. Vorher bietet der Editor sie nicht an.
    private(set) var onDemandAvailable = false
    /// Ob der Server einmalige Aufgaben mit Punkten kennt. Vorher ist „Einmalig“
    /// im Editor wie bisher eine Aufgabe ohne Punkte.
    private(set) var onceAvailable = false
    /// Ob der Server Rezepte kennt; erst dann lassen sich Rezeptbücher teilen.
    private(set) var recipesAvailable = false
    /// Rezepte und Rezeptbücher im Haushalt: ID zum Haushalt (nach dem letzten Abgleich).
    private(set) var recipeHouseholds: [UUID: UUID] = [:]
    /// Ob der Server Gewohnheiten kennt und die App ihren Abgleich anbietet.
    /// Erst dann fragt sie danach und zeigt den Schalter.
    private(set) var habitsAvailable = false
    /// Antwort der Person für das angemeldete Konto auf diesem Gerät.
    private(set) var habitSyncChoice = HabitSyncConsent.Choice.undecided
    /// Ob auf dem Server noch Gewohnheiten dieses Kontos liegen, soweit bekannt.
    private(set) var habitsOnServer = false
    /// Gerade wird ein- oder ausgeschaltet oder gelöscht.
    private(set) var isChangingHabitSync = false
    /// Gerade wird abgemeldet oder das Konto gelöscht. Beides entscheidet, was
    /// auf dem Gerät bleibt; dabei darf niemand vom Server löschen.
    var isLeavingAccount: Bool { departures > 0 }
    private var departures = 0
    var isHabitSyncLocked: Bool { isChangingHabitSync || isLeavingAccount }
    /// Ergebnis des letzten Schritts, steht unter dem Schalter.
    private(set) var habitSyncMessage: HabitSyncMessage?
    /// Vor dem Löschen ließ sich nicht alles abgleichen: Die Person entscheidet.
    var asksToEraseUnsynced = false
    /// Konto, zu dem `habitSyncChoice` gehört.
    @ObservationIgnored private var habitSyncUser: UUID?
    /// Warum Rezepte, Bücher oder Gewohnheiten nur auf diesem Gerät bleiben (Grenzen); nil, wenn alles abgeglichen ist.
    private(set) var keptLocalMessage: String?
    var errorMessage: String?
    /// Gesetzt, wenn der Abgleich wegen vieler Löschungen angehalten hat und
    /// eine Bestätigung braucht.
    var pendingDeletions: Int?

    private let logger = Logger(subsystem: "de.pasukistudio.elyra-vita", category: "Sync")
    @ObservationIgnored private var saveObserver: NSObjectProtocol?
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var context: ModelContext?
    /// Während eines Abgleichs angefordert: danach gleich noch einmal.
    @ObservationIgnored private var needsAnotherRun = false
    /// Während eines Abgleichs wurde gespeichert. Das kann der Abgleich selbst
    /// sein oder eine Eingabe, die er nicht mehr mitgenommen hat.
    @ObservationIgnored private var savedDuringSync = false
    /// Ob seit dem letzten vollständigen Lauf hier gespeichert wurde. Sonst
    /// lädt der Abgleich nur hoch, wenn vom Server etwas kam.
    @ObservationIgnored private var localChanges = SyncLocalChanges()
    /// Beim Start und beim Zurückkehren in die App: Haushalte nach dem nächsten
    /// Abgleich sofort neu laden statt gedrosselt.
    @ObservationIgnored private var reloadHouseholdsNow = true

    /// Was gerade zu sehen ist; bestimmt den Takt (`SyncCadence`).
    @ObservationIgnored private var freshness = SyncFreshness.idle
    /// Ende des letzten Laufs, auch eines gescheiterten.
    @ObservationIgnored private var lastRunAt: Date?
    /// Gescheiterte Läufe in Folge.
    @ObservationIgnored private var failures = 0
    /// Hier gespeichert und noch nicht hochgeladen (oder seit dem Öffnen noch
    /// kein Lauf geglückt): Dann wird auf jeder Seite so oft versucht wie bei offenen Listen.
    @ObservationIgnored private var hasUnsentSave = false
    @ObservationIgnored private var wasInBackground = true
    @ObservationIgnored private var inactiveSince: Date?
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    @ObservationIgnored private var isOnline = true

    /// So lange nach der letzten Änderung wird gewartet, bevor hochgeladen wird.
    private nonisolated static let debounce: Duration = .seconds(3)

    // MARK: - Automatisch abgleichen

    /// Merkt sich den Speicher und gleicht kurz nach jeder lokalen Änderung ab.
    func start(container: ModelContainer) {
        guard saveObserver == nil, BackendClient.isConfigured else { return }
        context = container.mainContext
        saveObserver = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.localDataSaved() }
        }
    }

    /// Eine Speicherung während eines Abgleichs wird nicht verworfen, sondern
    /// führt danach zu einem weiteren Lauf (siehe `sync`).
    private func localDataSaved() {
        localChanges.saved()
        hasUnsentSave = true
        ChoreReminders.dataChanged()
        if isSyncing {
            savedDuringSync = true
        } else {
            scheduleSync()
        }
    }

    /// Die App ist im Vordergrund: nach echtem Öffnen sofort abgleichen und
    /// regelmäßig nachfragen. Nach kurzer Unterbrechung (Kontrollzentrum) läuft
    /// der Takt einfach weiter.
    func appBecameActive() {
        guard context != nil else { return }
        let isReturn = SyncCadence.isReturn(wasInBackground: wasInBackground, inactiveSince: inactiveSince, now: .now)
        wasInBackground = false
        inactiveSince = nil
        guard isReturn else { return }
        failures = 0
        reloadHouseholdsNow = true
        ChoreReminders.forgetPlan()
        // Vorsichtig: Nach der Rückkehr einmal alles vergleichen.
        localChanges.saved()
        // Bis zum ersten Erfolg nicht lange warten.
        hasUnsentSave = true
        // Ein Lauf aus dem Hintergrund kann angehalten worden sein: danach noch einer.
        if isSyncing { needsAnotherRun = true } else { scheduleSync(after: .zero) }
        // Der sofortige Lauf zählt schon: Der Takt beginnt danach.
        lastRunAt = .now
        restartPolling()
        watchNetwork()
    }

    func appBecameInactive() {
        if inactiveSince == nil { inactiveSince = .now }
    }

    /// Eine andere Seite ist zu sehen. Braucht sie frischere Daten, als der
    /// letzte Lauf geholt hat, wird sofort abgeglichen.
    func show(_ freshness: SyncFreshness) {
        guard freshness != self.freshness else { return }
        self.freshness = freshness
        // Wer jetzt hinschaut, wartet keine lange Pause nach Fehlern ab.
        if freshness != .idle { failures = 0 }
        if pollTask != nil { restartPolling() }
    }

    private func restartPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = self?.timeToNextRun() else { return }
                if wait > 0 {
                    // Danach neu rechnen: Inzwischen kann ein anderer Lauf gewesen sein.
                    try? await Task.sleep(for: .seconds(wait))
                    continue
                }
                // Als eigene Aufgabe: Ein neuer Takt bricht keinen laufenden Abgleich ab.
                await Task { [weak self] in await self?.runScheduled() }.value
            }
        }
    }

    /// Der laufende Takt kann auf eine lange Pause eingestellt sein; nach einem
    /// Fehler zählt die für den nächsten Versuch.
    private func runFailed() {
        localChanges.runFailed()
        failures += 1
        lastRunAt = .now
        if pollTask != nil { restartPolling() }
    }

    private func timeToNextRun() -> TimeInterval {
        let interval = SyncCadence.interval(
            hasUnsentSave ? .live : freshness, failures: failures,
            isLowPower: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
        return SyncCadence.wait(lastRunAt: lastRunAt, now: .now, interval: interval)
    }

    private func runScheduled() async {
        await syncIfSignedIn()
        // Auch ohne Anmeldung, wenn gar kein Lauf stattfand.
        lastRunAt = .now
        if failures == 0, !isSyncing { hasUnsentSave = false }
    }

    /// Kommt das Netz zurück, gilt wieder der normale Takt statt der Pause nach Fehlern.
    private func watchNetwork() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { @Sendable [weak self] path in
            let isOnline = path.status == .satisfied
            Task { @MainActor [weak self] in self?.networkChanged(isOnline: isOnline) }
        }
        monitor.start(queue: .main)
        pathMonitor = monitor
    }

    private func networkChanged(isOnline: Bool) {
        let cameBack = isOnline && !self.isOnline
        self.isOnline = isOnline
        guard cameBack, failures > 0, pollTask != nil else { return }
        failures = 0
        restartPolling()
    }

    /// Die App ist im Hintergrund: letzten Stand hochladen, dann nicht mehr nachfragen.
    func appLeftForeground() {
        wasInBackground = true
        pollTask?.cancel()
        pollTask = nil
        pathMonitor?.cancel()
        pathMonitor = nil
        isOnline = true
        scheduleSync(after: .zero)
    }

    private func scheduleSync(after delay: Duration = SyncCoordinator.debounce) {
        // Änderungen, die der Abgleich selbst speichert, lösen keinen neuen aus.
        guard !isSyncing else { return }
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            if delay != .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            await self?.syncIfSignedIn()
        }
    }

    /// Gleicht nur ab, wenn eine Anmeldung gespeichert ist; offline oder ohne Konto geschieht nichts.
    func syncIfSignedIn() async {
        await syncIfSignedIn(afterSaves: false)
    }

    private func syncIfSignedIn(afterSaves: Bool) async {
        guard let context, BackendClient.isConfigured,
              BackendClient.shared.auth.currentSession != nil else { return }
        await sync(context: context, afterSaves: afterSaves)
    }

    /// Ob nach einem Lauf wegen Speicherungen währenddessen noch einer folgt.
    /// Der Abgleich speichert selbst; ein Nachlauf, der nichts hochgeladen hat,
    /// beendet deshalb die Kette, sonst liefe sie endlos.
    nonisolated static func needsRunAfterSaves(savedDuringSync: Bool, afterSaves: Bool, uploaded: Int) -> Bool {
        savedDuringSync && (!afterSaves || uploaded > 0)
    }

    /// Zeigt, wann zuletzt abgeglichen wurde, auch nach einem Neustart.
    func loadLastSync() async {
        guard let user = try? await BackendClient.shared.auth.session.user.id else { return }
        let state = SyncStateStore(user: user).load()
        // Ohne Änderung wird der Stand nur selten gesichert; hier kann ein neuerer Lauf bekannt sein.
        lastSyncAt = [lastSyncAt, state.lastSyncAt].compactMap(\.self).max()
        apply(listHouseholds: Self.sharedLists(in: state))
        pointsAvailable = state.includesPoints
        multipleWeekdaysAvailable = state.includesWeekdays
        timesPerPeriodAvailable = state.includesTimes
        skippingAvailable = state.skippingAvailable
        onDemandAvailable = state.includesOnDemand
        onceAvailable = state.includesOnce
        applyRecipes(state)
        applyHabits(state, user: user)
    }

    /// Gleicht jetzt ab; läuft schon einer, gleich danach noch einmal. Für
    /// Änderungen, die der Server gemacht hat (Abhaken mit Punkten).
    func syncSoon() async {
        if isSyncing {
            needsAnotherRun = true
            return
        }
        await syncIfSignedIn()
    }

    /// Holt den Stand des Servers und kehrt erst zurück, wenn er da ist, damit die
    /// Hintergrundzeit so lange reicht (die Uhr fragt nach dem Stand). Läuft schon
    /// ein Abgleich, wird auf dessen Ende gewartet statt ein zweiter angehängt;
    /// nur wenn er scheiterte (etwa beim Wechsel in den Hintergrund angehalten),
    /// folgt ein eigener.
    func syncAndWait(limit: Duration = .seconds(20)) async {
        let askedAt = Date.now
        if isSyncing {
            guard await Self.waitForEnd(limit: limit, isRunning: { self.isSyncing }) else { return }
            if let lastSyncAt, lastSyncAt >= askedAt { return }
        }
        await syncIfSignedIn()
    }

    /// Wartet, bis `isRunning` endet; `false`, wenn das länger als `limit` dauert.
    static func waitForEnd(
        limit: Duration, interval: Duration = .milliseconds(100), isRunning: () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + limit
        while isRunning() {
            guard ContinuousClock.now < deadline, !Task.isCancelled else { return false }
            try? await Task.sleep(for: interval)
        }
        return true
    }

    /// Name aus dem Profil der App (neueste Einstellungen, wie in den Ansichten).
    private static func ownName(in context: ModelContext) -> String {
        var descriptor = FetchDescriptor<UserSettings>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor).first?.name) ?? ""
    }

    private func apply(listHouseholds lists: [UUID: UUID]) {
        guard lists != listHouseholds || sharedListIDs != Set(lists.keys) else { return }
        listHouseholds = lists
        sharedListIDs = Set(lists.keys)
    }

    private func applyRecipes(_ state: SyncState) {
        recipesAvailable = state.recipesAvailable
        let shared = Self.sharedRecipes(in: state)
        if shared != recipeHouseholds { recipeHouseholds = shared }
        keptLocalMessage = SyncKeptLocal.message(for: state.keptLocal)
    }

    private func applyHabits(_ state: SyncState, user: UUID) {
        habitSyncUser = user
        habitsAvailable = HabitSyncConsent.isOffered && state.habitsAvailable
        habitSyncChoice = HabitSyncConsent.choice(for: user)
    }

    // MARK: - Gewohnheiten ein- und ausschalten, vom Server löschen

    /// Antwort auf die Frage oder Umlegen des Schalters. Ausschalten stoppt den
    /// Abgleich ab dem nächsten Lauf; hier und auf dem Server bleibt alles, wie es ist.
    /// Eingeschaltet ist erst, wenn der Server die Zustimmung festgehalten hat.
    func setHabitSync(_ enabled: Bool) {
        guard let user = habitSyncUser, !isHabitSyncLocked else { return }
        habitSyncMessage = nil
        // Auch vor dem Einschalten: Damit ist die Frage beantwortet.
        if habitSyncChoice.isOn { habitsOnServer = true }
        HabitSyncConsent.set(.off, for: user)
        habitSyncChoice = .off
        guard enabled else {
            Task { await syncSoon() }
            return
        }
        isChangingHabitSync = true
        Task {
            defer { isChangingHabitSync = false }
            do {
                try await requireAccount(user)
                try await habitServerData(user).enable()
                habitsOnServer = true
            } catch {
                logger.error("Gewohnheiten einschalten fehlgeschlagen: \(error.localizedDescription)")
                habitSyncMessage = .notEnabled
            }
            guard habitSyncUser == user else { return }
            habitSyncChoice = HabitSyncConsent.choice(for: user)
            if habitSyncChoice.isOn { Task { await syncSoon() } }
        }
    }

    /// Fragt nach, ob noch etwas zu löschen da ist. Ohne Netz bleibt der bisherige Stand.
    func refreshHabitsOnServer() async {
        guard habitsAvailable, !isChangingHabitSync, let user = habitSyncUser,
              let found = try? await SupabaseSyncBackend().hasHabitsOnServer(),
              habitSyncUser == user, !isChangingHabitSync else { return }
        habitsOnServer = found
        // Die Meldung von vorhin passt nicht mehr, etwa wenn nur die Antwort verloren ging.
        if !found, habitSyncMessage == .notErased { habitSyncMessage = .erased }
        if found, habitSyncMessage == .erased { habitSyncMessage = nil }
    }

    /// Löscht die Gewohnheiten vom Server; hier bleibt alles. Ist der Abgleich
    /// an, holt er vorher noch, was nur dort liegt. Gelingt das nicht, wird
    /// nachgefragt (`asksToEraseUnsynced`) statt etwas zu verlieren.
    func eraseHabits(evenIfUnsynced: Bool = false) async {
        guard let user = habitSyncUser, !isHabitSyncLocked else { return }
        asksToEraseUnsynced = false
        isChangingHabitSync = true
        defer { isChangingHabitSync = false }
        habitSyncMessage = nil
        if let epoch = HabitSyncConsent.epoch(for: user), !evenIfUnsynced {
            let askedAt = Date.now
            await syncAndWait()
            guard habitSyncUser == user else { return }
            habitSyncChoice = HabitSyncConsent.choice(for: user)
            if habitSyncChoice == .erasedElsewhere,
               (try? await SupabaseSyncBackend().hasHabitsOnServer()) == false, habitSyncUser == user {
                // Ein anderes Gerät war schneller, es gibt nichts mehr zu löschen.
                habitsOnServer = false
                habitSyncMessage = .erased
                return
            }
            guard habitSyncUser == user else { return }
            guard let lastSyncAt, lastSyncAt >= askedAt, failures == 0, !isSyncing,
                  habitServerData(user).hasSynced(epoch: epoch) else {
                // Nur eine Frage auf einmal; der nächste Lauf fragt wieder.
                pendingDeletions = nil
                asksToEraseUnsynced = true
                return
            }
        }
        do {
            // Auch wenn es gleich scheitert: Von hier geht nichts mehr hoch.
            HabitSyncConsent.set(.off, for: user)
            try await pausingSync {
                try await requireAccount(user)
                try await habitServerData(user).erase()
            }
            habitsOnServer = false
            habitSyncMessage = .erased
        } catch {
            logger.error("Gewohnheiten vom Server löschen fehlgeschlagen: \(error.localizedDescription)")
            habitSyncMessage = .notErased
            // Unbekannt: Der Knopf bleibt für den nächsten Versuch.
            habitsOnServer = true
        }
        guard habitSyncUser == user else { return }
        habitSyncChoice = HabitSyncConsent.choice(for: user)
        // Was während der Pause gespeichert wurde, geht jetzt hoch.
        Task { await syncSoon() }
    }

    private func habitServerData(_ user: UUID) -> HabitServerData {
        HabitServerData(backend: SupabaseSyncBackend(), store: SyncStateStore(user: user), user: user)
    }

    /// Zwischen Anzeige und Tippen kann das Konto gewechselt haben.
    private func requireAccount(_ user: UUID) async throws {
        guard try await BackendClient.shared.auth.session.user.id == user else { throw CancellationError() }
    }

    /// Rezepte und Rezeptbücher, die in einem Haushalt liegen.
    nonisolated static func sharedRecipes(in state: SyncState) -> [UUID: UUID] {
        let prefixes = [SyncTable.recipes, SyncTable.recipeBooks].map { "\($0.rawValue)/" }
        let pairs: [(UUID, UUID)] = state.householdOf.compactMap { key, household in
            guard let prefix = prefixes.first(where: key.hasPrefix),
                  let id = UUID(uuidString: String(key.dropFirst(prefix.count))),
                  let household = UUID(uuidString: household) else { return nil }
            return (id, household)
        }
        return Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }

    private static func sharedLists(in state: SyncState) -> [UUID: UUID] {
        let prefixes = [SyncTable.shoppingLists, SyncTable.todoLists].map { "\($0.rawValue)/" }
        let pairs: [(UUID, UUID)] = state.householdOf.compactMap { key, household in
            guard let prefix = prefixes.first(where: key.hasPrefix),
                  let list = UUID(uuidString: String(key.dropFirst(prefix.count))),
                  let household = UUID(uuidString: household) else { return nil }
            return (list, household)
        }
        return Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }

    /// Löscht den lokalen Abgleichstand und, wenn gewünscht, die Listen und die
    /// abgeglichenen Rezepte und Gewohnheiten dieses Geräts.
    func prepareSignOut(keepingLocalData: Bool, context: ModelContext) async {
        departures += 1
        defer { departures -= 1 }
        while isChangingHabitSync { try? await Task.sleep(for: .milliseconds(100)) }
        await ChoreReminders.removeAll()
        // Solange die Sitzung noch gilt: keine Pushes dieses Kontos mehr hierher.
        await PushRegistration.shared.prepareSignOut()
        guard !keepingLocalData else {
            // Der Abgleichstand bleibt für dieses Konto liegen; nur die Anzeige
            // ("geteilt", "zuletzt abgeglichen") endet mit der Anmeldung.
            // Erledigungen gehen trotzdem: Ihr Zählerstand beginnt beim nächsten
            // Anmelden wieder bei 0, dann kommen sie vollständig zurück.
            do {
                if let user = try? await BackendClient.shared.auth.session.user.id {
                    // Nicht neben einem laufenden Abgleich, der seinen Stand noch sichert.
                    try await pausingSync {
                        let store = SyncStateStore(user: user)
                        var state = store.load()
                        try habitServerData(user).rememberOwner(known: state, keepingLocalData: true, in: context)
                        state.completionCursors = [:]
                        try store.save(state)
                    }
                }
                try SyncLocalStore.removeCompletions(keeping: nil, in: context)
                try context.save()
            } catch {
                context.rollback()
                logger.error("Erledigungen entfernen fehlgeschlagen: \(error.localizedDescription)")
            }
            forgetDisplayState()
            return
        }
        do {
            let user = try? await BackendClient.shared.auth.session.user.id
            var removedHabits = 0
            // Ein Abgleich, der gerade läuft oder hier dazwischenkommt, hielte das
            // Entfernte für gelöscht und löschte es auch auf dem Server.
            try await withoutSync {
                // Rezepte nur, soweit der Server sie hat; was nur hier liegt, bleibt.
                if let user {
                    var state = SyncStateStore(user: user).load()
                    // Gewohnheiten nur, wenn der Server sie jetzt noch hat; sonst
                    // wäre hier womöglich die letzte Kopie.
                    state.habitsEnabled = await habitServerData(user).serverStillHasHabits(known: state)
                    try habitServerData(user).rememberOwner(known: state, keepingLocalData: false, in: context)
                    try SyncLocalStore.removeSyncedRecipes(known: state, in: context)
                    removedHabits = try SyncLocalStore.removeSyncedHabits(known: state, in: context)
                }
                try SyncLocalStore.removeAll(in: context)
                // Ohne Warten dazwischen: Zeilen und Abgleichstand gehen zusammen.
                if let user { SyncStateStore(user: user).remove() }
            }
            // An entfernte Gewohnheiten erinnert dieses Gerät nicht mehr.
            if removedHabits > 0 { Task { await HabitNotificationService.reschedule(in: context) } }
        } catch {
            context.rollback()
            logger.error("Lokale Listen entfernen fehlgeschlagen: \(error.localizedDescription)")
            errorMessage = error.localizedDescription
        }
    }

    #if DEBUG
    /// Für Bildschirmfotos ohne Konto (siehe `ChoreDemo`).
    func useDemoState(sharedListIDs: Set<UUID>) {
        self.sharedListIDs = sharedListIDs
        pointsAvailable = true
        multipleWeekdaysAvailable = true
        timesPerPeriodAvailable = true
        skippingAvailable = true
        onDemandAvailable = true
        onceAvailable = true
    }
    #endif

    private func forgetDisplayState() {
        // Anderes Konto oder neuer Stand: beim nächsten Lauf alles vergleichen.
        localChanges.saved()
        lastSyncAt = nil
        lastReport = nil
        sharedListIDs = []
        listHouseholds = [:]
        pointsAvailable = false
        multipleWeekdaysAvailable = false
        timesPerPeriodAvailable = false
        skippingAvailable = false
        onDemandAvailable = false
        onceAvailable = false
        recipesAvailable = false
        recipeHouseholds = [:]
        habitsAvailable = false
        habitSyncChoice = .undecided
        habitSyncUser = nil
        habitsOnServer = false
        habitSyncMessage = nil
        asksToEraseUnsynced = false
        keptLocalMessage = nil
        // Preise gehören zum Konto; ohne Anmeldung bleibt keiner auf dem Gerät.
        ChorePrizes.shared.clear()
    }

    /// Führt `work` aus, ohne dass nebenher abgeglichen wird: Ein laufender
    /// Abgleich würde sonst den Stand eines gelöschten Kontos neu schreiben.
    func withoutSync(_ work: () async throws -> Void) async throws {
        departures += 1
        defer { departures -= 1 }
        try await pausingSync {
            try await work()
            forgetDisplayState()
        }
    }

    /// Wie `withoutSync`, die Anzeige bleibt aber stehen (gleiches Konto).
    private func pausingSync(_ work: () async throws -> Void) async throws {
        pauses += 1
        defer { pauses -= 1 }
        debounceTask?.cancel()
        while isSyncing { try await Task.sleep(for: .milliseconds(100)) }
        try await work()
    }

    func sync(context: ModelContext, force: Bool = false) async {
        await sync(context: context, force: force, afterSaves: false)
    }

    /// `afterSaves`: Dieser Lauf holt Speicherungen nach, die während des
    /// vorigen Laufs geschahen.
    private func sync(context: ModelContext, force: Bool = false, afterSaves: Bool) async {
        guard !isSyncing, !isPaused else { return }
        isSyncing = true
        savedDuringSync = false
        // Speicherungen ab hier gelten für den nächsten Lauf.
        let hasLocalChanges = localChanges.beginRun() || force
        errorMessage = nil
        pendingDeletions = nil
        var uploaded = 0
        var habitReminders: Task<Void, Never>?
        defer {
            isSyncing = false
            lastRunAt = .now
            let rerunForSaves = Self.needsRunAfterSaves(
                savedDuringSync: savedDuringSync, afterSaves: afterSaves, uploaded: uploaded
            )
            savedDuringSync = false
            if needsAnotherRun || rerunForSaves {
                needsAnotherRun = false
                Task { await self.syncIfSignedIn(afterSaves: rerunForSaves) }
            }
        }
        do {
            let user = try await BackendClient.shared.auth.session.user.id
            let store = SyncStateStore(user: user)
            let habitEpoch = HabitSyncConsent.epoch(for: user)
            let engine = SyncEngine(backend: SupabaseSyncBackend(), store: store,
                                    offersHabits: HabitSyncConsent.isOffered,
                                    habitEpoch: habitEpoch,
                                    onHabitsErased: {
                                        if let habitEpoch { HabitSyncConsent.markErased(epoch: habitEpoch, for: user) }
                                    },
                                    onHabitsChanged: {
                                        // Anderswo abgehakt, geändert oder gelöscht: Die
                                        // Erinnerungen hier ziehen nach.
                                        habitReminders = Task { await HabitNotificationService.reschedule(in: context) }
                                    })
            let report = try await engine.run(scope: user, context: context, force: force, localChanges: hasLocalChanges)
            uploaded = report.uploaded + report.deletedOnServer
            lastReport = report
            lastSyncAt = .now
            failures = 0
            if !savedDuringSync { hasUnsentSave = false }
            let state = store.load()
            apply(listHouseholds: Self.sharedLists(in: state))
            pointsAvailable = state.includesPoints
            multipleWeekdaysAvailable = state.includesWeekdays
            timesPerPeriodAvailable = state.includesTimes
            skippingAvailable = state.skippingAvailable
            onDemandAvailable = state.includesOnDemand
            onceAvailable = state.includesOnce
            applyRecipes(state)
            applyHabits(state, user: user)
            // Zwei Geräte mit je einer unberührten Standardliste: eine geht wieder.
            let shared = sharedListIDs
            TodoDefaultList.removeRedundant(in: context, isShared: { shared.contains($0) })
            ChorePrizes.shared.keep(lists: sharedListIDs)
            await ChoreReminders.refreshIfNeeded(in: context)
            let forceHouseholds = reloadHouseholdsNow
            reloadHouseholdsNow = false
            await HouseholdService.shared.refreshAfterSync(ownName: Self.ownName(in: context), force: forceHouseholds)
            await PushRegistration.shared.refresh(hasHousehold: !HouseholdService.shared.households.isEmpty)
        } catch let SyncError.tooManyDeletions(count) {
            runFailed()
            pendingDeletions = count
        } catch {
            runFailed()
            logger.error("Abgleich fehlgeschlagen: \(error.localizedDescription)")
            errorMessage = error.localizedDescription
        }
        // Abwarten: Im Hintergrund hält iOS die App nach dem Abgleich an, womöglich
        // zwischen dem Löschen und dem neuen Anlegen der Erinnerungen.
        await habitReminders?.value
    }
}

/// Was nach dem Ein- oder Ausschalten oder Löschen unter dem Schalter steht.
enum HabitSyncMessage {
    case notEnabled
    case erased
    case notErased

    var isError: Bool { self != .erased }

    var text: String {
        switch self {
        case .notEnabled: "Nicht eingeschaltet. Prüfe die Internetverbindung und versuche es noch einmal."
        case .erased: "Vom Server gelöscht. Auf diesem Gerät ist alles noch da."
        case .notErased: "Nicht gelöscht. Der Abgleich ist auf diesem Gerät aus. Prüfe die Internetverbindung und versuche das Löschen noch einmal."
        }
    }
}

/// Merkt sich, ob seit dem letzten vollständigen Abgleich lokal gespeichert
/// wurde. Beginnt mit `true`: Der erste Lauf nach dem Start vergleicht alles.
/// Scheitert ein Lauf, gilt die Änderung weiter als offen.
struct SyncLocalChanges {
    private(set) var pending = true

    mutating func saved() {
        pending = true
    }

    /// Beginn eines Laufs: ob er die lokalen Zeilen vergleichen muss.
    /// Speicherungen während des Laufs gelten für den nächsten.
    mutating func beginRun() -> Bool {
        defer { pending = false }
        return pending
    }

    mutating func runFailed() {
        pending = true
    }
}

/// Stößt den automatischen Abgleich an, wenn die App aktiv wird oder in den Hintergrund geht.
struct AutoSyncModifier: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content.onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active: SyncCoordinator.shared.appBecameActive()
            case .background: SyncCoordinator.shared.appLeftForeground()
            case .inactive: SyncCoordinator.shared.appBecameInactive()
            @unknown default: break
            }
        }
    }
}
