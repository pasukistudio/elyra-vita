import Foundation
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
    private var isPaused = false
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

    /// So lange nach der letzten Änderung wird gewartet, bevor hochgeladen wird.
    private nonisolated static let debounce: Duration = .seconds(3)
    /// So oft wird bei geöffneter App nach Änderungen anderer gefragt.
    private static let pollInterval: Duration = .seconds(45)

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
        if isSyncing {
            savedDuringSync = true
        } else {
            scheduleSync()
        }
    }

    /// Die App ist im Vordergrund: sofort abgleichen und regelmäßig nachfragen.
    func appBecameActive() {
        guard context != nil else { return }
        reloadHouseholdsNow = true
        // Vorsichtig: Nach der Rückkehr einmal alles vergleichen.
        localChanges.saved()
        scheduleSync(after: .zero)
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.pollInterval)
                guard !Task.isCancelled else { return }
                await self?.syncIfSignedIn()
            }
        }
    }

    /// Die App ist im Hintergrund: letzten Stand hochladen, dann nicht mehr nachfragen.
    func appLeftForeground() {
        pollTask?.cancel()
        pollTask = nil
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
        lastSyncAt = state.lastSyncAt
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

    /// Name aus dem Profil der App (neueste Einstellungen, wie in den Ansichten).
    private static func ownName(in context: ModelContext) -> String {
        var descriptor = FetchDescriptor<UserSettings>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor).first?.name) ?? ""
    }

    private func apply(listHouseholds lists: [UUID: UUID]) {
        listHouseholds = lists
        sharedListIDs = Set(lists.keys)
    }

    private func applyRecipes(_ state: SyncState) {
        recipesAvailable = state.recipesAvailable
        recipeHouseholds = Self.sharedRecipes(in: state)
        keptLocalMessage = SyncKeptLocal.message(for: state.keptLocal)
    }

    private func applyHabits(_ state: SyncState, user: UUID) {
        habitSyncUser = user
        habitsAvailable = HabitSyncConsent.isOffered && state.habitsAvailable
        habitSyncChoice = HabitSyncConsent.choice(for: user)
    }

    /// Antwort auf die Frage oder Umlegen des Schalters. Ausschalten stoppt den
    /// Abgleich ab dem nächsten Lauf; hier und auf dem Server bleibt alles, wie es ist.
    func setHabitSync(_ enabled: Bool) {
        guard let user = habitSyncUser else { return }
        HabitSyncConsent.set(enabled ? .on : .off, for: user)
        habitSyncChoice = enabled ? .on : .off
        Task { await syncSoon() }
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
        await ChoreReminders.removeAll()
        // Solange die Sitzung noch gilt: keine Pushes dieses Kontos mehr hierher.
        await PushRegistration.shared.prepareSignOut()
        guard !keepingLocalData else {
            // Der Abgleichstand bleibt für dieses Konto liegen; nur die Anzeige
            // ("geteilt", "zuletzt abgeglichen") endet mit der Anmeldung.
            // Erledigungen gehen trotzdem: Ihr Zählerstand beginnt beim nächsten
            // Anmelden wieder bei 0, dann kommen sie vollständig zurück.
            if let user = try? await BackendClient.shared.auth.session.user.id {
                let store = SyncStateStore(user: user)
                var state = store.load()
                state.completionCursors = [:]
                try? store.save(state)
            }
            do {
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
            // Rezepte nur, soweit der Server sie hat; was nur hier liegt, bleibt.
            var removedHabits = 0
            if let user {
                var state = SyncStateStore(user: user).load()
                try SyncLocalStore.removeSyncedRecipes(known: state, in: context)
                // Gewohnheiten ebenso, und nur, wenn sie hier gerade abgeglichen werden.
                state.habitsEnabled = HabitSyncConsent.isEnabled(for: user)
                removedHabits = try SyncLocalStore.removeSyncedHabits(known: state, in: context)
            }
            try SyncLocalStore.removeAll(in: context)
            // An entfernte Gewohnheiten erinnert dieses Gerät nicht mehr.
            if removedHabits > 0 { await HabitNotificationService.reschedule(in: context) }
            if let user {
                SyncStateStore(user: user).remove()
            }
            forgetDisplayState()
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
        keptLocalMessage = nil
        // Preise gehören zum Konto; ohne Anmeldung bleibt keiner auf dem Gerät.
        ChorePrizes.shared.clear()
    }

    /// Führt `work` aus, ohne dass nebenher abgeglichen wird: Ein laufender
    /// Abgleich würde sonst den Stand eines gelöschten Kontos neu schreiben.
    func withoutSync(_ work: () async throws -> Void) async throws {
        isPaused = true
        defer { isPaused = false }
        debounceTask?.cancel()
        while isSyncing { try await Task.sleep(for: .milliseconds(100)) }
        try await work()
        forgetDisplayState()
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
        defer {
            isSyncing = false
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
            let engine = SyncEngine(backend: SupabaseSyncBackend(), store: store,
                                    offersHabits: HabitSyncConsent.isOffered,
                                    syncsHabits: HabitSyncConsent.isEnabled(for: user),
                                    onHabitsMerged: {
                                        // An die alten IDs erinnert dieses Gerät nicht mehr.
                                        Task { await HabitNotificationService.reschedule(in: context) }
                                    })
            let report = try await engine.run(scope: user, context: context, force: force, localChanges: hasLocalChanges)
            uploaded = report.uploaded + report.deletedOnServer
            lastReport = report
            lastSyncAt = .now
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
            await ChoreReminders.refresh(in: context)
            let forceHouseholds = reloadHouseholdsNow
            reloadHouseholdsNow = false
            await HouseholdService.shared.refreshAfterSync(ownName: Self.ownName(in: context), force: forceHouseholds)
            await PushRegistration.shared.refresh(hasHousehold: !HouseholdService.shared.households.isEmpty)
        } catch let SyncError.tooManyDeletions(count) {
            localChanges.runFailed()
            pendingDeletions = count
        } catch {
            localChanges.runFailed()
            logger.error("Abgleich fehlgeschlagen: \(error.localizedDescription)")
            errorMessage = error.localizedDescription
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
            default: break
            }
        }
    }
}
