import Foundation
import Observation
import WatchConnectivity
import WatchKit

/// Ein Eintrag, den das iPhone noch nicht bestätigt hat.
struct PendingWeight: Codable, Equatable, Identifiable, WatchPending {
    var request: WatchWeightRequest
    /// Wann er zuletzt an das iPhone gegeben wurde.
    var sentAt: Date?

    var id: UUID { request.id }
}

/// Hält die Warteschlange der Uhr und den letzten Stand vom iPhone. Die Uhr
/// hat kein Konto: sie schickt nur an das iPhone und wartet auf dessen Antwort.
@Observable
final class WatchWeightStore: NSObject, WCSessionDelegate {
    private static let queueKey = "watch.weightQueue"
    private static let stateKey = "watch.weightState"
    private static let receivedKey = "watch.lastReceivedAt"

    /// Einträge ohne Bestätigung des iPhones.
    private(set) var queue: [PendingWeight] = []
    /// Letzter Wert und Datum, wie das iPhone sie schickte.
    private(set) var state = WatchWeightState(kilograms: nil, date: nil)
    /// Rückmeldung zum zuletzt gespeicherten Eintrag.
    private(set) var feedback = WatchSaveFeedback()
    /// Wasser nutzt dieselbe Sitzung zum iPhone.
    /// Wann die Uhr zuletzt einen Stand vom iPhone bekam.
    private(set) var lastReceivedAt: Date? = UserDefaults.standard.object(forKey: WatchWeightStore.receivedKey) as? Date
    let water = WatchWaterStore()
    let habits = WatchHabitStore()
    let lists = WatchListStore()

    override init() {
        super.init()
        if let stored = WatchDefaults.load([PendingWeight].self, key: Self.queueKey) {
            queue = stored
        }
        if let stored = WatchDefaults.load(WatchWeightState.self, key: Self.stateKey) {
            state = stored
        }
        #if DEBUG
        if WatchChoreDemo.isRequested {
            state = WatchChoreDemo.isNotLoaded ? .init(kilograms: nil, date: nil) : WatchChoreDemo.weightState()
            lastReceivedAt = WatchChoreDemo.isNotLoaded ? nil : .now
        }
        #endif
    }

    // MARK: - Start der Crown

    /// Das letzte Gewicht, sonst ein Mittelwert.
    var startValue: Double {
        state.kilograms.map(WatchWeightRequest.rounded) ?? 70
    }

    // MARK: - Speichern

    /// Legt den Eintrag in die Warteschlange und schickt ihn ans iPhone.
    func save(kilograms: Double) {
        let request = WatchWeightRequest(kilograms: WatchWeightRequest.rounded(kilograms))
        guard request.isValid else { return }
        feedback.saving(request.id)
        queue.append(PendingWeight(request: request, sentAt: nil))
        persistQueue()
        flush()
    }

    /// Schickt alles, was noch nicht raus ist oder zu lange ohne Antwort.
    /// `transferUserInfo` wartet auf der Uhr, bis das iPhone erreichbar ist,
    /// weckt die App dort aber nicht; deshalb geht bei Erreichbarkeit auch eine
    /// Nachricht raus. `resendingAll`: Das iPhone ist gerade wieder erreichbar,
    /// alles Offene geht sofort raus (die IDs machen Doppeltes unschädlich).
    func flush(resendingAll: Bool = false) {
        // Zu lange wartende Zeilen enden auch ohne Verbindung.
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else {
            lists.flush()
            return
        }
        let now = Date()
        WatchOutbox.send(
            &queue, now: now, reachable: WCSession.default.isReachable, isDue: resendingAll ? { _ in true } : nil,
            userInfo: { try WatchWeightMessage.userInfo(for: $0.request) }, deliver: WCSession.default.deliver
        )
        persistQueue()
        water.flush(resendingAll: resendingAll)
        habits.flush(resendingAll: resendingAll)
        lists.flush(now: now, resendingAll: resendingAll)
        requestStateIfDue(now: now)
    }

    /// Etwas wartet noch auf eine Antwort des iPhones.
    var hasWaiting: Bool {
        !queue.isEmpty || !water.queue.isEmpty || !habits.queue.isEmpty || lists.hasWaiting
    }

    /// Die App ist vorne: Offenes senden und nach dem neuesten Stand fragen,
    /// auch wenn der gezeigte von heute ist (jemand anderes kann die Einkaufsliste
    /// geändert haben). Ist das iPhone noch nicht erreichbar, holt
    /// `sessionReachabilityDidChange` die Anfrage nach.
    func appBecameActive() {
        stateRequests.appBecameActive()
        flush()
    }

    /// Die App ist im Hintergrund: Eine offene Anfrage entfällt.
    func appLeftForeground() {
        stateRequests.appLeftForeground()
    }

    /// Solange die App vorne ist und etwas wartet: regelmäßig senden und
    /// zu lange Wartendes beenden, auch wenn niemand tippt. Bei offener Liste
    /// (`isListOpen`) auch regelmäßig nach dem Stand fragen. Endet mit der Aufgabe.
    func keepFlushingWhileWaiting(isListOpen: () -> Bool) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(Self.waitingTick))
            guard !Task.isCancelled else { return }
            if hasWaiting { flush() }
            requestStateIfDue(now: .now, isListOpen: isListOpen())
        }
    }

    /// Takt der Wiederholung bei offener App.
    private static let waitingTick: TimeInterval = 15
    /// Wann nach einem neuen Stand gefragt wird.
    private var stateRequests = WatchStateRequestThrottle()

    /// Das iPhone schickt von sich aus erst nach einer Änderung dort einen neuen
    /// Stand, und geschlossen gleicht es nicht mit dem Server ab. Deshalb fragt
    /// die Uhr nach, sobald es erreichbar ist (es wird dafür geweckt): nach dem
    /// Öffnen, bei offener Liste und (immer seltener) wenn der Stand von gestern ist.
    private func requestStateIfDue(now: Date, isListOpen: Bool = false) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let session = WCSession.default
        // Auch die Listen: „Erledigt heute“ und „Heute dran“ hängen am Tag.
        let receivedToday = lastReceivedAt.map { Calendar.current.isDate($0, inSameDayAs: now) } ?? false
        let isStale = habits.isStale || !receivedToday
        let isFirst = stateRequests.isFirstSinceOpening
        guard stateRequests.takeRequest(now: now, reachable: session.isReachable, isListOpen: isListOpen, isStale: isStale)
        else { return }
        session.sendMessage(WatchHabitMessage.stateRequest(isRepeat: !isFirst), replyHandler: nil) { @Sendable [weak self] _ in
            // Kommt nicht auf dem Hauptthread an.
            Task { @MainActor in self?.stateRequests.sendingFailed(wasFirst: isFirst) }
        }
    }

    // MARK: - Antworten

    private func handle(_ reply: WatchWeightReply) {
        if feedback.handle(reply: reply.id, accepted: reply.isAccepted, in: &queue) {
            persistQueue()
        }
    }

    private func apply(state received: WatchWeightState) {
        state = received
        WatchDefaults.save(received, key: Self.stateKey)
    }

    private func markReceived() {
        let now = Date()
        lastReceivedAt = now
        stateRequests.stateReceived()
        UserDefaults.standard.set(now, forKey: Self.receivedKey)
    }

    private func persistQueue() {
        WatchDefaults.save(queue, key: Self.queueKey)
    }

    func start() {
        #if DEBUG
        // Sonst ersetzt der Stand eines gekoppelten iPhones die Beispieldaten.
        if WatchChoreDemo.isRequested { return }
        #endif
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    // MARK: - WCSessionDelegate

    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        guard activationState == .activated else { return }
        let received = WatchWeightMessage.state(from: session.receivedApplicationContext)
        let receivedWater = WatchWaterMessage.state(from: session.receivedApplicationContext)
        let receivedHabits = WatchHabitMessage.state(from: session.receivedApplicationContext)
        let receivedLists = WatchListMessage.state(from: session.receivedApplicationContext)
        Task { @MainActor in
            if let received { self.apply(state: received) }
            if let receivedWater { self.water.apply(state: receivedWater) }
            if let receivedHabits { self.habits.apply(state: receivedHabits) }
            if let receivedLists { self.lists.apply(state: receivedLists) }
            self.flush()
        }
    }

    /// Das iPhone ist wieder da: Was wartet, geht sofort als Nachricht raus
    /// (sie weckt die App dort), statt auf die nächste Runde zu warten.
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        guard session.isReachable else { return }
        Task { @MainActor in self.flush(resendingAll: true) }
    }

    nonisolated func session(
        _ session: WCSession,
        didFinish userInfoTransfer: WCSessionUserInfoTransfer,
        error: Error?
    ) {
        guard error != nil, let request = WatchHabitMessage.request(from: userInfoTransfer.userInfo) else { return }
        Task { @MainActor in self.habits.transferFailed(request) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if let reply = WatchWeightMessage.reply(from: userInfo) {
            Task { @MainActor in self.handle(reply) }
        }
        if let reply = WatchWaterMessage.reply(from: userInfo) {
            Task { @MainActor in self.water.handle(reply) }
        }
        dispatchChoreReplies(userInfo)
    }

    /// Antworten zu Aufgaben mit Punkten kommen auch als Nachricht (sofort,
    /// solange die App offen ist); doppelt ankommende erkennt `WatchListStore`.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        dispatchChoreReplies(message)
    }

    nonisolated private func dispatchChoreReplies(_ info: [String: Any]) {
        if let reply = WatchListMessage.choreReply(from: info) {
            Task { @MainActor in self.lists.handle(reply) }
        }
        if let reply = WatchListMessage.choreUndoReply(from: info) {
            Task { @MainActor in self.lists.handle(reply) }
        }
    }

    nonisolated func session(
        _ session: WCSession,
        didReceiveApplicationContext applicationContext: [String: Any]
    ) {
        Task { @MainActor in self.markReceived() }
        if let received = WatchWeightMessage.state(from: applicationContext) {
            Task { @MainActor in self.apply(state: received) }
        }
        if let received = WatchWaterMessage.state(from: applicationContext) {
            Task { @MainActor in self.water.apply(state: received) }
        }
        if let received = WatchHabitMessage.state(from: applicationContext) {
            Task { @MainActor in self.habits.apply(state: received) }
        }
        if let received = WatchListMessage.state(from: applicationContext) {
            Task { @MainActor in self.lists.apply(state: received) }
        }
    }
}
