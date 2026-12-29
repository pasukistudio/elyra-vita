import Foundation
import HealthKit
import OSLog
import SwiftData
import UIKit

// MARK: - Beobachtung in Apple Health

/// Beobachtung und Hintergrund-Zustellung von Apple Health, damit die Logik
/// ohne HealthKit getestet werden kann.
@MainActor
protocol HabitHealthObserving: AnyObject {
    /// Legt die Beobachtung einer Kennzahl an. `onUpdate` läuft je Auslösung;
    /// erst danach meldet die Beobachtung HealthKit das Ende, auch bei Fehlern.
    func startObserving(
        _ metric: HabitAutoMetric,
        onUpdate: @escaping @MainActor @Sendable (Error?) async -> Void
    ) throws
    func stopObserving(_ metric: HabitAutoMetric)
    func enableBackgroundDelivery(for metric: HabitAutoMetric, frequency: HKUpdateFrequency) async throws
    func disableBackgroundDelivery(for metric: HabitAutoMetric) async throws
}

/// Die echte Beobachtung über `HKObserverQuery`.
@MainActor
final class HealthKitHabitObserver: HabitHealthObserving {
    private var queries: [HabitAutoMetric: HKObserverQuery] = [:]

    private var store: HKHealthStore { HealthKitService.shared.healthStore }

    func startObserving(
        _ metric: HabitAutoMetric,
        onUpdate: @escaping @MainActor @Sendable (Error?) async -> Void
    ) throws {
        guard queries[metric] == nil else { return }
        guard !HealthKitService.isDisabledForCurrentProcess, HKHealthStore.isHealthDataAvailable(),
              let type = metric.healthObjectType as? HKSampleType
        else { throw HealthKitError.unavailable }
        let query = Self.makeQuery(type: type, onUpdate: onUpdate)
        queries[metric] = query
        store.execute(query)
    }

    func stopObserving(_ metric: HabitAutoMetric) {
        guard let query = queries.removeValue(forKey: metric) else { return }
        store.stop(query)
    }

    func enableBackgroundDelivery(for metric: HabitAutoMetric, frequency: HKUpdateFrequency) async throws {
        guard let type = metric.healthObjectType else { throw HealthKitError.unavailable }
        try await store.enableBackgroundDelivery(for: type, frequency: frequency)
    }

    func disableBackgroundDelivery(for metric: HabitAutoMetric) async throws {
        guard let type = metric.healthObjectType else { throw HealthKitError.unavailable }
        try await store.disableBackgroundDelivery(for: type)
    }

    /// Außerhalb des Hauptthreads gebaut: HealthKit ruft den Block auf einer
    /// eigenen Warteschlange. Der Abschluss-Block läuft immer, auch nach einem
    /// Fehler, sonst stellt HealthKit nach einigen Versuchen nicht mehr zu.
    private nonisolated static func makeQuery(
        type: HKSampleType,
        onUpdate: @escaping @MainActor @Sendable (Error?) async -> Void
    ) -> HKObserverQuery {
        HKObserverQuery(sampleType: type, predicate: nil) { _, completionHandler, error in
            Task { @MainActor in
                await onUpdate(error)
                completionHandler()
            }
        }
    }
}

// MARK: - Hintergrund-Zustellung

/// Hakt Gewohnheiten mit Health-Automatik auch ab, wenn die App geschlossen
/// ist: HealthKit weckt die App bei neuen Werten, dann läuft dieselbe
/// Auswertung wie beim Öffnen (`HabitAutoCheckService.refreshAndReschedule`).
///
/// Beobachtet wird nur, was Gewohnheiten mit Automatik brauchen und wofür schon
/// nach dem Leserecht gefragt wurde. Hier wird nie selbst gefragt.
@MainActor
final class HabitHealthBackgroundDelivery {
    static let shared = HabitHealthBackgroundDelivery(
        observer: HealthKitHabitObserver(),
        reader: HealthKitService.shared,
        autoCheck: .shared
    )

    /// Mehrere Auslösungen kurz hintereinander (Schritte und Energie kommen
    /// meist zusammen) teilen sich eine Auswertung.
    nonisolated static let coalesceDelay: Duration = .seconds(2)
    /// Nach Speicherungen wird die Beobachtung gebündelt angepasst.
    nonisolated static let updateDelay: Duration = .seconds(1)
    private static let deliveredKey = "habitHealthBackgroundDelivery.metrics"

    /// Wie oft HealthKit die App höchstens weckt. Schritte, Energie und
    /// Trainingsminuten ändern sich laufend; für sie lässt Apple ohnehin
    /// höchstens stündlich zu (Schritte auch bei `.immediate`), und stündlich
    /// schont den Akku. Schlaf kommt selten, meist morgens auf einmal; sofort,
    /// damit die Erinnerung nach dem Aufwachen gar nicht erst stehen bleibt.
    nonisolated static func frequency(for metric: HabitAutoMetric) -> HKUpdateFrequency {
        switch metric {
        case .steps, .activeEnergy, .workoutMinutes: .hourly
        case .sleepHours: .immediate
        }
    }

    /// Kennzahlen, die aktive Gewohnheiten mit Automatik brauchen.
    static func metricsToObserve(_ habits: [Habit]) -> Set<HabitAutoMetric> {
        Set(habits.filter { !$0.isArchived && $0.hasHealthAutomation }.compactMap(\.autoMetric))
    }

    private let observer: any HabitHealthObserving
    private let reader: any HabitHealthReading
    private let autoCheck: HabitAutoCheckService
    private let defaults: UserDefaults
    private let notificationCenter: NotificationCenter
    private let coalesceDelay: Duration
    private let logger = Logger.vita("HabitAutoBackground")

    private var context: ModelContext?
    private var notificationObservers: [NSObjectProtocol] = []
    /// Laufende Beobachtungen; gelten nur bis zum Ende des Prozesses.
    private(set) var observed: Set<HabitAutoMetric> = []
    /// In diesem Start schon bei HealthKit eingeschaltet.
    private var enabledThisLaunch: Set<HabitAutoMetric> = []
    private var isUpdating = false
    private var updateAgain = false
    private var pendingUpdate: Task<Void, Never>?
    private var pendingRun: Task<Void, Never>?
    /// Eine Auslösung kam, als das iPhone gesperrt war.
    private(set) var deferredUntilUnlock = false
    /// Zahl der Auswertungen, für die Tests.
    private(set) var runs = 0

    /// Ob Health-Daten lesbar sind; bei gesperrtem iPhone nicht.
    var isProtectedDataAvailable: () -> Bool = { UIApplication.shared.isProtectedDataAvailable }
    /// Hält die App im Hintergrund wach; liefert den Block zum Beenden.
    var beginBackgroundWork: (String) -> () -> Void = { name in
        let work = HabitBackgroundWork(name: name)
        return { work.end() }
    }
    /// Nach neuen Haken: zum Server hochladen. Die Uhr bekommt den Stand schon
    /// über die Speicherung (`WatchSync`), die Erinnerungen plant
    /// `refreshAndReschedule` neu.
    var afterCheck: (ModelContext) async -> Void = { _ in
        await SyncCoordinator.shared.syncSoon()
    }
    /// Laufendes Hochladen nach neuen Haken, für die Tests.
    private(set) var afterCheckTask: Task<Void, Never>?

    init(
        observer: any HabitHealthObserving,
        reader: any HabitHealthReading,
        autoCheck: HabitAutoCheckService,
        defaults: UserDefaults = .standard,
        notificationCenter: NotificationCenter = .default,
        coalesceDelay: Duration = HabitHealthBackgroundDelivery.coalesceDelay
    ) {
        self.observer = observer
        self.reader = reader
        self.autoCheck = autoCheck
        self.defaults = defaults
        self.notificationCenter = notificationCenter
        self.coalesceDelay = coalesceDelay
    }

    /// Kennzahlen, deren Zustellung bei HealthKit eingeschaltet ist. Bleibt über
    /// Neustarts erhalten, damit sie beim Start sofort wieder beobachtet und
    /// ohne Gewohnheiten wieder ausgeschaltet werden.
    private(set) var delivered: Set<HabitAutoMetric> {
        get { Set((defaults.stringArray(forKey: Self.deliveredKey) ?? []).compactMap(HabitAutoMetric.init(rawValue:))) }
        set { defaults.set(newValue.map(\.rawValue).sorted(), forKey: Self.deliveredKey) }
    }

    // MARK: - Start

    /// Gehört in den Start der App, auch wenn HealthKit sie im Hintergrund
    /// weckt: Beobachtungen gelten nur im laufenden Prozess. Die schon
    /// zugestellten Kennzahlen werden darum sofort und ohne Warten wieder
    /// beobachtet, alles Weitere gleicht `update()` danach ab.
    func start(context: ModelContext) {
        guard self.context == nil else { return }
        self.context = context
        let wanted = Self.metricsToObserve(habits(in: context))
        for metric in delivered.intersection(wanted).sorted(by: { $0.rawValue < $1.rawValue }) {
            observe(metric)
        }
        notificationObservers = [
            notificationCenter.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleUpdate() }
            },
            notificationCenter.addObserver(
                forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleUpdate() }
            },
            notificationCenter.addObserver(
                forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.protectedDataBecameAvailable() }
            },
        ]
        Task { await update() }
    }

    /// Gebündelt nach Änderungen: Gewohnheit mit Automatik neu, geändert,
    /// archiviert oder gelöscht.
    private func scheduleUpdate() {
        pendingUpdate?.cancel()
        pendingUpdate = Task { [weak self] in
            try? await Task.sleep(for: Self.updateDelay)
            guard !Task.isCancelled else { return }
            await self?.update()
        }
    }

    // MARK: - Abgleich

    /// Beobachtet genau die gebrauchten Kennzahlen mit Leserecht und schaltet
    /// die Zustellung für die übrigen aus.
    func update() async {
        if isUpdating {
            updateAgain = true
            return
        }
        isUpdating = true
        defer { isUpdating = false }
        repeat {
            updateAgain = false
            await reconcile()
        } while updateAgain
    }

    private func reconcile() async {
        guard let context else { return }
        var wanted = Self.metricsToObserve(habits(in: context))
        // Nur nachsehen, nie fragen: Ohne Anfrage im Editor bleibt es aus.
        for metric in wanted.subtracting(observed) where await reader.access(for: metric) != .requested {
            wanted.remove(metric)
        }

        for metric in observed.subtracting(wanted) {
            observer.stopObserving(metric)
            observed.remove(metric)
            logger.info("Beobachtung beendet: \(metric.rawValue, privacy: .public)")
        }
        for metric in wanted.subtracting(observed).sorted(by: { $0.rawValue < $1.rawValue }) {
            observe(metric)
        }

        for metric in delivered.subtracting(wanted) {
            do {
                try await observer.disableBackgroundDelivery(for: metric)
                delivered.remove(metric)
                enabledThisLaunch.remove(metric)
                logger.info("Zustellung ausgeschaltet: \(metric.rawValue, privacy: .public)")
            } catch {
                logger.error("Zustellung nicht ausgeschaltet (\(metric.rawValue, privacy: .public)): \(error.localizedDescription, privacy: .public)")
            }
        }
        // Einmal je Start einschalten, auch wenn HealthKit es sich gemerkt hat.
        let toEnable = wanted.intersection(observed).subtracting(enabledThisLaunch)
        for metric in toEnable.sorted(by: { $0.rawValue < $1.rawValue }) {
            do {
                try await observer.enableBackgroundDelivery(for: metric, frequency: Self.frequency(for: metric))
                enabledThisLaunch.insert(metric)
                delivered.insert(metric)
            } catch {
                // Etwa ohne Berechtigung im Profil: Die Beobachtung wirkt dann
                // nur bei geöffneter App, der nächste Start versucht es erneut.
                logger.error("Zustellung nicht eingeschaltet (\(metric.rawValue, privacy: .public)): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func observe(_ metric: HabitAutoMetric) {
        guard !observed.contains(metric) else { return }
        do {
            try observer.startObserving(metric) { [weak self] error in
                await self?.healthDataChanged(metric, error: error)
            }
            observed.insert(metric)
        } catch {
            logger.error("Beobachtung nicht gestartet (\(metric.rawValue, privacy: .public)): \(error.localizedDescription, privacy: .public)")
        }
    }

    private func habits(in context: ModelContext) -> [Habit] {
        (try? context.fetch(FetchDescriptor<Habit>())) ?? []
    }

    // MARK: - Auslösung

    /// HealthKit meldet neue Werte. Kehrt erst nach der Auswertung zurück; erst
    /// dann meldet die Beobachtung HealthKit das Ende.
    func healthDataChanged(_ metric: HabitAutoMetric, error: Error?) async {
        if let error {
            logger.error("Beobachtung meldet Fehler (\(metric.rawValue, privacy: .public)): \(error.localizedDescription, privacy: .public)")
            return
        }
        await runCoalesced()
    }

    /// Die Uhr-App wurde geöffnet und fragt nach dem Stand: dieselbe Auswertung
    /// wie bei neuen Werten, denn HealthKit weckt höchstens stündlich. Gesperrt
    /// wird nichts gelesen, sondern nach dem Entsperren nachgeholt.
    func watchAskedForState() async {
        await runCoalesced()
    }

    /// Wartet kurz und wertet dann einmal aus. Wer währenddessen auslöst,
    /// wartet auf denselben Lauf. Wer nach dem Start der Auswertung auslöst,
    /// bekommt einen eigenen; `refresh` hängt ihn dann an den laufenden an.
    private func runCoalesced() async {
        if let pendingRun {
            await pendingRun.value
            return
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: coalesceDelay)
            pendingRun = nil
            await runAutoCheck()
        }
        pendingRun = task
        await task.value
    }

    private func runAutoCheck() async {
        guard let context else { return }
        // Gesperrt sind die Daten verschlüsselt; HealthKit lieferte nur Fehler.
        guard isProtectedDataAvailable() else {
            deferredUntilUnlock = true
            logger.info("iPhone gesperrt, Auswertung nach dem Entsperren")
            return
        }
        deferredUntilUnlock = false
        runs += 1
        let endWork = beginBackgroundWork("habit-auto-check")
        defer { endWork() }
        let checked = await autoCheck.refreshAndReschedule(in: context)
        guard checked > 0 else { return }
        logger.info("Im Hintergrund abgehakt: \(checked, privacy: .public)")
        // Mit eigener Hintergrundzeit: HealthKit soll nicht auf das Netz warten.
        let endUpload = beginBackgroundWork("habit-auto-upload")
        let afterCheck = afterCheck
        afterCheckTask = Task {
            await afterCheck(context)
            endUpload()
        }
    }

    /// Nach dem Entsperren eine verschobene Auswertung nachholen.
    func protectedDataBecameAvailable() {
        guard deferredUntilUnlock else { return }
        let endWork = beginBackgroundWork("habit-auto-check-unlock")
        Task {
            await runCoalesced()
            endWork()
        }
    }
}

/// Hält die App im Hintergrund wach, bis `end()` gerufen wird oder die Zeit abläuft.
@MainActor
private final class HabitBackgroundWork {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    init(name: String) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
