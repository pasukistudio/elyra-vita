import Foundation
import OSLog
import SwiftData
import SwiftUI
import UIKit
import WatchConnectivity

// MARK: - Transport

/// Weg zur Uhr. Hinter einem Protokoll, damit sich die Regeln des
/// Connectors ohne gekoppelte Uhr testen lassen.
@MainActor
protocol WatchWeightTransport: AnyObject {
    /// Eine Uhr ist gekoppelt, die App darauf installiert und die Sitzung aktiv.
    var canSend: Bool { get }
    func send(context: [String: Any]) throws
    /// Antwort auf einen Eintrag der Uhr (garantierte Zustellung).
    func send(reply: [String: Any])

    /// Die Sitzung ist bereit oder der Koppelstatus hat sich geändert.
    var onReady: (() -> Void)? { get set }
    /// Die Uhr bittet um den neuesten Stand; `true`: eine Wiederholung bei offener App.
    var onStateRequest: ((_ isRepeat: Bool) -> Void)? { get set }
    var onRequest: ((WatchWeightRequest) -> Void)? { get set }
    var onWaterRequest: ((WatchWaterRequest) -> Void)? { get set }
    var onWaterUndo: ((WatchWaterUndo) -> Void)? { get set }
    var onHabitRequest: ((WatchHabitRequest) -> Void)? { get set }
    var onListRequest: ((WatchListToggle) -> Void)? { get set }
    var onChoreRequest: ((WatchChoreRequest) -> Void)? { get set }
    var onChoreUndo: ((WatchChoreUndo) -> Void)? { get set }
    /// Setzt den Delegaten und aktiviert die Sitzung.
    func start()
}

// MARK: - WatchConnector

/// Nimmt Gewichte und Wasser von der Uhr an, schreibt sie nach Apple Health und schickt
/// der Uhr den letzten Stand.
@MainActor
final class WatchConnector {
    private let transport: WatchWeightTransport
    private let health: WeightHealthWriter
    private let waterHealth: WaterHealthWriter
    private let logger = Logger.vita("WatchWeight")

    private var context: ModelContext?
    private var waiting: [WatchWeightRequest] = []
    private var waitingWater: [WatchWaterRequest] = []
    private var waitingChores: [WatchChoreRequest] = []
    private let chores: WatchChoreIntake
    private var lastSentState: WatchWeightState?
    private var lastSentWaterState: WatchWaterState?
    private var lastSentHabitState: WatchHabitState?
    private var lastSentListState: WatchListState?
    /// Zuletzt bearbeitete Listen-Haken der Uhr, für `WatchListState.handled`.
    private var handledListToggles: [UUID] = []
    private let pendingDefaults: UserDefaults
    /// Gleicht die Listen mit dem Server ab. Läuft in der Hintergrundaufgabe
    /// der Uhrnachricht, damit der Haken auch bei gesperrtem iPhone gleich
    /// hochgeladen wird und nicht erst nach dem Entsperren.
    private let syncLists: @MainActor () async -> Void
    /// Holt Änderungen anderer Geräte vom Server, wenn die Uhr nach dem Stand
    /// fragt, und wartet auch auf einen schon laufenden Abgleich.
    private let fetchLists: @MainActor () async -> Void
    /// Wertet die Health-Automatik der Gewohnheiten aus.
    private let checkHabits: @MainActor () async -> Void
    /// Laufendes Auffrischen nach einer Anfrage der Uhr.
    private var refresh: Task<Void, Never>?
    /// Ob das laufende Auffrischen auch Apple Health auswertet.
    private var refreshChecksHabits = false

    private static let pendingWeightKey = "watch.pendingHealthWeight"
    private static let pendingWaterKey = "watch.pendingHealthWater"

    init(
        transport: WatchWeightTransport,
        health: WeightHealthWriter? = nil,
        waterHealth: WaterHealthWriter? = nil,
        chores: WatchChoreIntake? = nil,
        pendingDefaults: UserDefaults = .standard,
        syncLists: (@MainActor () async -> Void)? = nil,
        checkHabits: (@MainActor () async -> Void)? = nil
    ) {
        self.transport = transport
        self.health = health ?? .shared
        self.waterHealth = waterHealth ?? .shared
        self.chores = chores ?? WatchChoreIntake()
        self.pendingDefaults = pendingDefaults
        self.syncLists = syncLists ?? { await SyncCoordinator.shared.syncSoon() }
        self.fetchLists = syncLists ?? { await SyncCoordinator.shared.syncAndWait() }
        self.checkHabits = checkHabits ?? { await HabitHealthBackgroundDelivery.shared.watchAskedForState() }
    }

    /// Der Speicher ist bekannt: Wartendes buchen, Stand senden.
    func attach(context: ModelContext) {
        self.context = context
        let requests = waiting
        waiting = []
        let waterRequests = waitingWater
        waitingWater = []
        let choreRequests = waitingChores
        waitingChores = []
        Task {
            for request in requests { await process(request) }
            for request in waterRequests { await process(request) }
            for request in choreRequests { await process(request) }
            pushState(force: false)
        }
    }

    /// Eine Nachricht der Uhr ist da. Ohne Speicher wartet sie.
    func receive(_ request: WatchWeightRequest) {
        guard context != nil else {
            waiting.append(request)
            return
        }
        Task { await process(request) }
    }

    /// Eine Wassermenge der Uhr ist da. Ohne Speicher wartet sie.
    func receive(_ request: WatchWaterRequest) {
        guard context != nil else {
            waitingWater.append(request)
            return
        }
        Task { await process(request) }
    }

    /// „Rückgängig" für eine Wassermenge. Die ID wird sofort gemerkt, auch ohne
    /// Speicher: eine noch wartende Menge wird dann nicht mehr gebucht.
    func process(_ undo: WatchWaterUndo) async {
        let removed = WatchWaterIntake.undo(undo, in: context, defaults: pendingDefaults)
        waitingWater.removeAll { $0.id == undo.id }
        removePending(undo.id.uuidString, key: Self.pendingWaterKey)
        if let info = try? WatchWaterMessage.userInfo(for: WatchWaterReply(id: undo.id, outcome: .undone)) {
            transport.send(reply: info)
        }
        if removed { pushState(force: false) }
        // Aus Apple Health nehmen, soweit der Zugriff das erlaubt (ohne Eintrag harmlos).
        await waterHealth.remove(id: undo.id)
    }

    /// Die Uhr fragt nach dem Stand: erst den hiesigen senden, dann beim Server
    /// und in Apple Health nachsehen. Neues geht über die Speicherung von selbst
    /// zur Uhr (`WatchSync.stateMayHaveChanged`). Fragt sie währenddessen noch
    /// einmal, wartet die Anfrage auf denselben Lauf. Kehrt erst danach zurück,
    /// damit die Hintergrundzeit so lange reicht. Eine Wiederholung bei offener
    /// Uhr-App (`isRepeat`) wertet Apple Health nicht noch einmal aus.
    func processStateRequest(isRepeat: Bool = false) async {
        pushState(force: true)
        if let refresh {
            let isMissingHabits = !isRepeat && !refreshChecksHabits
            await refresh.value
            if isMissingHabits { await checkHabits() }
            return
        }
        refreshChecksHabits = !isRepeat
        let task = Task { [fetchLists, checkHabits] in
            async let lists: Void = fetchLists()
            if !isRepeat { await checkHabits() }
            await lists
        }
        refresh = task
        await task.value
        refresh = nil
    }

    /// Abhaken von der Uhr: Zustand setzen, Erinnerungen neu planen, Stand zurück.
    func process(_ request: WatchHabitRequest) async {
        guard let context else { return }
        WatchHabitIntake.apply(request, in: context)
        pushState(force: false)
        await HabitNotificationService.reschedule(in: context)
    }

    /// Abhaken von Einkauf oder Aufgabe auf der Uhr.
    func process(_ request: WatchListToggle) async {
        guard let context else { return }
        let changed = WatchListIntake.apply(request, in: context)
        // Auch ein verworfener Haken kommt in den Stand: Sonst bliebe er auf
        // der Uhr stehen und ginge immer wieder raus.
        handledListToggles.removeAll { $0 == request.id }
        handledListToggles.append(request.id)
        handledListToggles = Array(handledListToggles.suffix(20))
        pushState(force: false)
        if changed { await syncLists() }
    }

    /// Abhaken mit Punkten von der Uhr: Der Server entscheidet, die Uhr bekommt
    /// in jedem Fall eine Antwort (außer bei einer doppelt zugestellten Anfrage,
    /// die gerade schon läuft).
    func process(_ request: WatchChoreRequest) async {
        guard let context else {
            if !waitingChores.contains(where: { $0.id == request.id }) { waitingChores.append(request) }
            return
        }
        await chores.complete(request, in: context) { reply in
            do {
                transport.send(reply: try WatchListMessage.userInfo(for: reply))
            } catch {
                logger.error("Antwort an die Uhr nicht kodiert: \(error.localizedDescription)")
            }
            pushState(force: false)
        }
    }

    /// Einen eigenen Haken „bei Bedarf“ von der Uhr aus zurücknehmen. Ohne
    /// Speicher bleibt es liegen; die Uhr schickt es später noch einmal.
    func process(_ undo: WatchChoreUndo) async {
        guard let context else { return }
        await chores.undo(undo, in: context) { reply in
            do {
                transport.send(reply: try WatchListMessage.userInfo(for: reply))
            } catch {
                logger.error("Antwort an die Uhr nicht kodiert: \(error.localizedDescription)")
            }
            pushState(force: false)
        }
    }

    /// Prüft und bucht eine Wassermenge, schreibt nach Health und antwortet.
    func process(_ request: WatchWaterRequest) async {
        guard let context else {
            waitingWater.append(request)
            return
        }
        let result = WatchWaterIntake.book(request, in: context, defaults: pendingDefaults)
        // Erst der Uhr antworten: Health kann im Hintergrund oder bei
        // gesperrtem iPhone lange brauchen oder scheitern.
        if let answer = result.reply, let info = try? WatchWaterMessage.userInfo(for: answer) {
            transport.send(reply: info)
        }
        pushState(force: false)
        if let entry = result.entry {
            let id = entry.id
            if await !waterHealth.write(entry) { addPending(id, key: Self.pendingWaterKey) }
        }
    }

    /// Prüft und bucht, schreibt nach Health und antwortet der Uhr.
    func process(_ request: WatchWeightRequest) async {
        guard let context else {
            waiting.append(request)
            return
        }
        let result = WatchWeightIntake.book(request, in: context)
        if let answer = result.reply, let info = try? WatchWeightMessage.userInfo(for: answer) {
            transport.send(reply: info)
        }
        pushState(force: false)
        if let entry = result.entry {
            let id = entry.id
            if await !health.write(entry) { addPending(id, key: Self.pendingWeightKey) }
        }
    }

    // MARK: - Health nachholen

    /// Einträge der Uhr, die Health beim ersten Versuch nicht annahm (zum
    /// Beispiel bei gesperrtem iPhone), werden später noch einmal geschrieben.
    func retryPendingHealthWrites() async {
        guard let context else { return }
        for idText in pendingIDs(key: Self.pendingWeightKey) {
            guard let id = UUID(uuidString: idText) else { removePending(idText, key: Self.pendingWeightKey); continue }
            let entries = (try? context.fetch(FetchDescriptor<WeightEntry>(predicate: #Predicate { $0.id == id }))) ?? []
            guard let entry = entries.first else { removePending(idText, key: Self.pendingWeightKey); continue }
            if await health.write(entry) { removePending(idText, key: Self.pendingWeightKey) }
        }
        for idText in pendingIDs(key: Self.pendingWaterKey) {
            guard let id = UUID(uuidString: idText) else { removePending(idText, key: Self.pendingWaterKey); continue }
            let entries = (try? context.fetch(FetchDescriptor<WaterEntry>(predicate: #Predicate { $0.id == id }))) ?? []
            guard let entry = entries.first else { removePending(idText, key: Self.pendingWaterKey); continue }
            if await waterHealth.write(entry) { removePending(idText, key: Self.pendingWaterKey) }
        }
    }

    var hasPendingHealthWrites: Bool {
        !pendingIDs(key: Self.pendingWeightKey).isEmpty || !pendingIDs(key: Self.pendingWaterKey).isEmpty
    }

    private func pendingIDs(key: String) -> [String] {
        pendingDefaults.stringArray(forKey: key) ?? []
    }

    private func addPending(_ id: UUID, key: String) {
        var ids = pendingIDs(key: key)
        if !ids.contains(id.uuidString) { ids.append(id.uuidString) }
        // Ohne Health-Zugriff sollen die offenen Kennungen nicht endlos wachsen.
        pendingDefaults.set(Array(ids.suffix(200)), forKey: key)
    }

    private func removePending(_ idText: String, key: String) {
        pendingDefaults.set(pendingIDs(key: key).filter { $0 != idText }, forKey: key)
    }

    /// Schickt den letzten Wert und das Datum, wenn sie sich geändert haben.
    func pushState(force: Bool) {
        guard let context, transport.canSend else { return }
        let state = WatchWeightIntake.latestState(in: context)
        let waterState = WatchWaterIntake.todayState(in: context)
        let habitState = WatchHabitIntake.todayState(in: context)
        var listState = WatchListIntake.state(in: context)
        listState.handled = handledListToggles.isEmpty ? nil : handledListToggles
        if !force, state == lastSentState, waterState == lastSentWaterState,
           habitState == lastSentHabitState, listState == lastSentListState { return }
        do {
            // Der Application Context ersetzt den früheren ganz: beide
            // Stände gehören in dieselbe Nachricht.
            var info = try WatchWeightMessage.context(for: state)
            info.merge(try WatchWaterMessage.context(for: waterState)) { first, _ in first }
            info.merge(try WatchHabitMessage.context(for: habitState)) { first, _ in first }
            info.merge(try WatchListMessage.context(for: listState)) { first, _ in first }
            try transport.send(context: info)
            lastSentListState = listState
            lastSentState = state
            lastSentWaterState = waterState
            lastSentHabitState = habitState
        } catch {
            logger.error("Stand nicht an die Uhr gesendet: \(error.localizedDescription)")
        }
    }
}

// MARK: - WatchConnectivity

/// Die echte Sitzung zur Uhr.
@MainActor
final class WCSessionWeightTransport: NSObject, WatchWeightTransport, WCSessionDelegate {
    /// Die Sitzung ist bereit oder der Koppelstatus hat sich geändert.
    var onReady: (() -> Void)?
    var onStateRequest: ((_ isRepeat: Bool) -> Void)?
    var onRequest: ((WatchWeightRequest) -> Void)?
    var onWaterRequest: ((WatchWaterRequest) -> Void)?
    var onWaterUndo: ((WatchWaterUndo) -> Void)?
    var onHabitRequest: ((WatchHabitRequest) -> Void)?
    var onListRequest: ((WatchListToggle) -> Void)?
    var onChoreRequest: ((WatchChoreRequest) -> Void)?
    var onChoreUndo: ((WatchChoreUndo) -> Void)?

    private var session: WCSession? {
        WCSession.isSupported() ? WCSession.default : nil
    }

    func start() {
        guard let session else { return }
        session.delegate = self
        session.activate()
    }

    var canSend: Bool {
        guard let session else { return false }
        #if targetEnvironment(simulator)
        // Im Simulator meldet die Kopplung die Uhr-App oft nicht als installiert.
        return session.activationState == .activated
        #else
        return session.activationState == .activated
            && session.isPaired
            && session.isWatchAppInstalled
        #endif
    }

    func send(context: [String: Any]) throws {
        try session?.updateApplicationContext(context)
    }

    func send(reply: [String: Any]) {
        session?.transferUserInfo(reply)
        // Antworten zu Aufgaben mit Punkten zusätzlich sofort, wenn die Uhr-App
        // offen ist: `transferUserInfo` kommt oft erst spät an. Die Uhr erkennt
        // die doppelte Antwort an der ID.
        let isChoreReply = WatchListMessage.choreReply(from: reply) != nil
            || WatchListMessage.choreUndoReply(from: reply) != nil
        if isChoreReply, let session, session.isReachable {
            session.sendMessage(reply, replyHandler: nil, errorHandler: nil)
        }
    }

    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        guard activationState == .activated else { return }
        Task { @MainActor in self.onReady?() }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.onReady?() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        dispatch(userInfo)
    }

    nonisolated func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any]
    ) {
        dispatch(message)
        if let isRepeat = WatchHabitMessage.stateRequestIsRepeat(message) {
            Task { @MainActor in self.onStateRequest?(isRepeat) }
        }
    }

    /// Anfragen der Uhr kommen als Übertragung oder als Nachricht, beide gleich verteilt.
    nonisolated private func dispatch(_ info: [String: Any]) {
        if let request = WatchWeightMessage.request(from: info) {
            Task { @MainActor in self.onRequest?(request) }
        }
        if let request = WatchWaterMessage.request(from: info) {
            Task { @MainActor in self.onWaterRequest?(request) }
        }
        if let undo = WatchWaterMessage.undo(from: info) {
            Task { @MainActor in self.onWaterUndo?(undo) }
        }
        if let request = WatchHabitMessage.request(from: info) {
            Task { @MainActor in self.onHabitRequest?(request) }
        }
        if let request = WatchListMessage.request(from: info) {
            Task { @MainActor in self.onListRequest?(request) }
        }
        if let request = WatchListMessage.choreRequest(from: info) {
            Task { @MainActor in self.onChoreRequest?(request) }
        }
        if let undo = WatchListMessage.choreUndo(from: info) {
            Task { @MainActor in self.onChoreUndo?(undo) }
        }
    }
}

// MARK: - WatchSync

/// Langlebiger Besitzer von Sitzung, Connector und Speicher. Entsteht beim
/// Start der App, unabhängig von Szene und Oberfläche: Weckt WatchConnectivity
/// das iPhone im Hintergrund, ist die Sitzung aktiv und der Speicher bekannt,
/// bevor die erste Nachricht ankommt.
@MainActor
final class WatchSync {
    static let shared = WatchSync()

    private let transport: WatchWeightTransport
    let connector: WatchConnector
    private var started = false
    /// Hält den Speicher am Leben, solange der Connector seinen Kontext nutzt.
    private var container: ModelContainer?
    private var saveObserver: NSObjectProtocol?
    /// Gebündeltes Senden nach Speicherungen (siehe `stateMayHaveChanged`).
    private var pendingPush: Task<Void, Never>?
    /// So lange nach der letzten Speicherung wird gewartet. Der Abgleich
    /// speichert je Tabelle; so wird der Stand dafür nur einmal gebaut.
    static let pushDelay: Duration = .milliseconds(400)

    init(
        transport: WatchWeightTransport? = nil,
        health: WeightHealthWriter? = nil,
        waterHealth: WaterHealthWriter? = nil,
        pendingDefaults: UserDefaults = .standard,
        syncLists: (@MainActor () async -> Void)? = nil,
        checkHabits: (@MainActor () async -> Void)? = nil
    ) {
        let transport = transport ?? WCSessionWeightTransport()
        self.transport = transport
        connector = WatchConnector(
            transport: transport,
            health: health,
            waterHealth: waterHealth,
            pendingDefaults: pendingDefaults,
            syncLists: syncLists,
            checkHabits: checkHabits
        )
    }

    /// Verbindet Speicher und Sitzung. Gehört in den Start der App.
    func start(container: ModelContainer) {
        guard !started else { return }
        started = true
        self.container = container
        // Der Speicher zuerst: Nachrichten, die gleich nach dem Aktivieren
        // der Sitzung eintreffen, werden sofort gebucht.
        connector.attach(context: container.mainContext)
        transport.onRequest = { [weak self] request in self?.run { await $0.process(request) } }
        transport.onWaterRequest = { [weak self] request in self?.run { await $0.process(request) } }
        transport.onWaterUndo = { [weak self] undo in self?.run { await $0.process(undo) } }
        transport.onHabitRequest = { [weak self] request in self?.run { await $0.process(request) } }
        transport.onListRequest = { [weak self] request in self?.run { await $0.process(request) } }
        transport.onChoreRequest = { [weak self] request in self?.run { await $0.process(request) } }
        transport.onChoreUndo = { [weak self] undo in self?.run { await $0.process(undo) } }
        transport.onReady = { [weak self] in self?.run { $0.pushState(force: true) } }
        // Nur eine Anfrage der Uhr gleicht ab, nicht jeder Start der Sitzung.
        transport.onStateRequest = { [weak self] isRepeat in
            self?.run { await $0.processStateRequest(isRepeat: isRepeat) }
        }
        saveObserver = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stateMayHaveChanged() }
        }
        transport.start()
    }

    /// Nach einer Speicherung: Stand kurz danach einmal bauen und senden, auch
    /// wenn in der Zwischenzeit weitere Speicherungen folgen. Antworten auf
    /// Nachrichten der Uhr senden weiter sofort (`WatchConnector`).
    func stateMayHaveChanged() {
        pendingPush?.cancel()
        // Wacht die App nur kurz auf, soll das Senden trotzdem zu Ende laufen.
        let background = BackgroundTask(name: "watch-state")
        let connector = connector
        pendingPush = Task { @MainActor in
            defer { background.end() }
            try? await Task.sleep(for: Self.pushDelay)
            guard !Task.isCancelled else { return }
            connector.pushState(force: false)
        }
    }

    /// Die App ist aktiv geworden: Stand senden, Health nachholen.
    func didBecomeActive() {
        connector.pushState(force: false)
        run { await $0.retryPendingHealthWrites() }
    }

    /// Führt die Arbeit mit einer Hintergrundaufgabe aus, damit sie auch
    /// zu Ende läuft, wenn das iPhone nur kurz für die Uhr aufgeweckt wurde.
    private func run(_ work: @escaping @MainActor (WatchConnector) async -> Void) {
        let connector = connector
        let task = BackgroundTask(name: "watch-sync")
        Task { @MainActor in
            await work(connector)
            task.end()
        }
    }
}

/// Hält die App im Hintergrund wach, bis `end()` gerufen wird.
@MainActor
private final class BackgroundTask {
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

// MARK: - SwiftUI

/// Wenn die App aktiv wird: Stand an die Uhr, ausstehende Health-Einträge nachholen.
private struct WatchConnectorModifier: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { WatchSync.shared.didBecomeActive() }
            }
            .task { WatchSync.shared.didBecomeActive() }
    }
}

extension View {
    /// Hält die Uhr auf dem Stand des iPhones, sobald die App aktiv ist.
    func syncsWithWatch() -> some View {
        modifier(WatchConnectorModifier())
    }
}
