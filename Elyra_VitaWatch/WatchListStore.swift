import Foundation
import Observation
import WatchConnectivity
import WatchKit

/// Eine Änderung, die das iPhone noch nicht bestätigt hat.
struct PendingListToggle: Codable, Equatable, Identifiable, WatchPending {
    var request: WatchListToggle
    var sentAt: Date?

    var id: UUID { request.id }
}

/// Die Frage vor dem Zurücknehmen eines Hakens.
struct ChoreUndoQuestion: Identifiable, Equatable {
    var tick: WatchChoreTick
    var taskID: UUID
    var title: String

    var id: UUID { tick.id }
}

/// Eine Aufgabe mit Punkten, wie die Uhr sie gerade zeigt.
struct ShownChore: Identifiable, Equatable {
    var item: WatchChoreItem
    /// Abgehakt laut iPhone oder bestätigt, bis der neue Stand da ist.
    var isDone: Bool
    /// Abgetippt, die Antwort des iPhones fehlt noch.
    var isPending: Bool
    var label: WatchChoreDay.Label
    /// Heute oder früher fällig und noch offen: zählt bei „offen“ mit.
    var countsAsOpen: Bool
    /// Heute abgehakt (laut iPhone oder von dieser Uhr bestätigt).
    var isDoneToday = false
    /// Noch nicht abhakbar: „ab So“. Nil, wenn es heute geht.
    var availableFrom: String?
    /// Die Haken von heute, je eine Zeile unter „Erledigt heute“ (bei anderen
    /// Arten nur, wenn das iPhone sie schickt).
    var ticks: [WatchChoreTick] = []
    var id: UUID { item.id }
    var isOnDemand: Bool { item.isOnDemand }
}

/// Einkaufs- und To-do-Listen vom iPhone und die noch offenen Änderungen.
/// Die Sitzung zum iPhone gehört `WatchWeightStore`.
@Observable
final class WatchListStore {
    private static let queueKey = "watch.listQueue"
    private static let stateKey = "watch.listState"
    private static let choreQueueKey = "watch.choreQueue"
    private static let choreConfirmedKey = "watch.choreConfirmed"
    private static let choreRetryKey = "watch.choreRetryIDs"
    private static let onDemandTicksKey = "watch.onDemandConfirmedTicks"
    private static let choreUndoQueueKey = "watch.choreUndoQueue"
    private static let choreUndoneKey = "watch.choreUndone"
    private static let choreAnsweredKey = "watch.choreAnswered"

    private(set) var queue: [PendingListToggle] = []
    private(set) var state: WatchListState?
    /// Wartende Haken und Zurücknehmen samt Bestätigtem (gemeinsam mit dem
    /// iPhone geprüft, siehe `WatchChoreWaiting`).
    private(set) var waiting = WatchChoreWaiting()
    /// Haken mit Punkten ohne Antwort des iPhones. Sie zählen erst, wenn es sie bestätigt.
    private(set) var choreQueue: [PendingChore] {
        get { waiting.chores }
        set { waiting.chores = newValue }
    }
    /// Bestätigte Haken je Aufgabe (Fälligkeit), bis der Stand des iPhones sie zeigt.
    private(set) var confirmedChores: [UUID: String] {
        get { waiting.confirmedChores }
        set { waiting.confirmedChores = newValue }
    }
    /// "Aufgabe/Fälligkeit" zur ID nach einem Verbindungsfehler: Ein neuer
    /// Versuch derselben Runde nimmt dieselbe ID, damit nichts doppelt zählt.
    private var retryIDs: [String: UUID] = [:]
    /// Bei Bedarf: bestätigte Haken dieser Uhr je Aufgabe, bis der Stand des
    /// iPhones sie kennt (für „Erledigt heute“).
    private(set) var confirmedTicks: [UUID: [WatchChoreTick]] {
        get { waiting.confirmedTicks }
        set { waiting.confirmedTicks = newValue }
    }
    /// Zurücknehmen ohne Antwort des iPhones.
    private(set) var undoQueue: [PendingChoreUndo] {
        get { waiting.undos }
        set { waiting.undos = newValue }
    }
    /// Zurückgenommene Haken, bis der Stand des iPhones sie nicht mehr zeigt.
    private(set) var undoneTicks: Set<UUID> {
        get { waiting.undoneTicks }
        set { waiting.undoneTicks = newValue }
    }
    /// Gefragt wird, bevor ein Haken zurückgenommen wird.
    var askingUndo: ChoreUndoQuestion?
    /// Meldung für die Ansicht, nur bei echten Fehlern (nicht gespeichert …).
    var notice: String?
    /// Gerade vom iPhone bestätigt: Die Zeile zeigt kurz die Punkte.
    var justConfirmed: UUID?
    /// Eben von hier abgehakt und bestätigt, je Aufgabe die ID der Erledigung:
    /// Solange die Zeile noch steht, nimmt ein Tipp auf den Kreis den Haken
    /// ohne Rückfrage zurück. Nur im Speicher, gilt nur für den Moment.
    private var recentCompletions: [UUID: UUID] = [:]

    init() {
        if let stored = WatchDefaults.load([PendingListToggle].self, key: Self.queueKey) {
            queue = stored
        }
        if let stored = WatchDefaults.load(WatchListState.self, key: Self.stateKey) {
            state = stored
        }
        choreQueue = WatchDefaults.load([PendingChore].self, key: Self.choreQueueKey) ?? []
        confirmedChores = WatchDefaults.load([UUID: String].self, key: Self.choreConfirmedKey) ?? [:]
        retryIDs = WatchDefaults.load([String: UUID].self, key: Self.choreRetryKey) ?? [:]
        confirmedTicks = WatchDefaults.load([UUID: [WatchChoreTick]].self, key: Self.onDemandTicksKey) ?? [:]
        undoQueue = WatchDefaults.load([PendingChoreUndo].self, key: Self.choreUndoQueueKey) ?? []
        undoneTicks = WatchDefaults.load(Set<UUID>.self, key: Self.choreUndoneKey) ?? []
        waiting.answered = WatchDefaults.load([UUID].self, key: Self.choreAnsweredKey) ?? []
        // Zeilen älterer Versionen ohne erstes Senden: ab jetzt gezählt.
        waiting.fillFirstSent(now: .now)
        #if DEBUG
        if WatchChoreDemo.isRequested {
            state = WatchChoreDemo.isNotLoaded ? nil : WatchChoreDemo.state()
        }
        #endif
    }

    func groups(_ kind: WatchListKind) -> [WatchListGroup] {
        let stored = (kind == .shopping ? state?.shopping : state?.todos) ?? []
        return stored.map { group in
            var shown = group
            shown.items = group.items.map { item in
                var copy = item
                if let pending = queue.last(where: { $0.request.itemID == item.id }) {
                    copy.isDone = pending.request.isDone
                }
                return copy
            }
            // Offene zuerst, ohne die Reihenfolge innerhalb zu ändern.
            shown.items = shown.items.filter { !$0.isDone } + shown.items.filter(\.isDone)
            return shown
        }
    }

    func openCount(_ kind: WatchListKind, now: Date = .now) -> Int {
        groups(kind).reduce(0) { $0 + openCount(in: $1, now: now) }
    }

    /// Wie auf dem iPhone: offene Einträge und Aufgaben mit Punkten, die heute
    /// oder früher fällig und noch nicht abgehakt sind.
    func openCount(in group: WatchListGroup, now: Date = .now) -> Int {
        group.items.filter { !$0.isDone }.count + chores(in: group, now: now).filter(\.countsAsOpen).count
    }

    /// „2 überfällig“ auf der Startseite und der Aufgabenseite.
    var overdueCount: Int {
        groups(.todo).reduce(0) { $0 + overdueCount(in: $1) }
    }

    func overdueCount(in group: WatchListGroup) -> Int {
        chores(in: group).count { $0.countsAsOpen && $0.label.urgency == .overdue }
    }

    // MARK: - Aufgaben mit Punkten

    /// Fällige und überfällige zuerst (wie vom iPhone sortiert, aber nach dem
    /// Datum der Uhr neu bewertet), dann kommende, abgehakte zuletzt.
    func chores(in group: WatchListGroup, now: Date = .now) -> [ShownChore] {
        let today = PlainDay.string(from: now)
        let shown = (group.chores ?? []).map { item in
            if item.isOnDemand { return onDemandChore(item, today: today) }
            // Der Haken von heute wurde von hier zurückgenommen: bis der neue
            // Stand kommt, gilt die Runde als offen.
            let undone = (item.todayTicks ?? []).contains { undoneTicks.contains($0.id) }
            let done = !undone && (item.isDone || confirmedChores[item.id] == item.nextDue)
            let pending = !done && choreQueue.contains { $0.request.taskID == item.id && $0.request.expectedDue == item.nextDue }
            let open = !done && WatchChoreDay.isDue(item.nextDue, today: today)
            let doneToday = !undone && (item.lastDoneOn == today || confirmedChores[item.id] == item.nextDue)
            let locked = !done && !pending && today < item.earliest
            // x-mal pro Woche/Monat: statt der Fälligkeit der Stand im Zeitraum.
            let label = item.progress.map { progress in
                WatchChoreDay.Label(
                    text: progress, urgency: open ? .today : .upcoming,
                    accessibilityText: open ? "\(progress), wird knapp" : progress
                )
            } ?? (item.isUndatedOnce
                ? WatchChoreDay.Label(text: "Einmalig", urgency: .upcoming, accessibilityText: "Einmalig")
                : WatchChoreDay.label(nextDue: item.nextDue, today: today))
            return ShownChore(
                item: item, isDone: done, isPending: pending, label: label, countsAsOpen: open,
                isDoneToday: doneToday && !pending,
                availableFrom: locked ? WatchChoreDay.shortPhrase(item.earliest, today: today) : nil,
                // Heute abgehakt: eine Zeile je Haken, der eigene lässt sich zurücknehmen.
                ticks: doneToday && !pending ? ticks(for: item, today: today) : []
            )
        }
        func rank(_ chore: ShownChore) -> Int {
            if chore.isDone { return 2 }
            return WatchChoreDay.isDue(chore.item.nextDue, today: today) ? 0 : 1
        }
        return shown.enumerated().sorted { a, b in
            let left = rank(a.element), right = rank(b.element)
            if left != right { return left < right }
            if a.element.item.nextDue != b.element.item.nextDue { return a.element.item.nextDue < b.element.item.nextDue }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// Bei Bedarf: nie fällig, nie erledigt; heute abgehakt laut iPhone oder
    /// von dieser Uhr bestätigt.
    private func onDemandChore(_ item: WatchChoreItem, today: String) -> ShownChore {
        let pending = choreQueue.contains { $0.request.taskID == item.id }
        let ticks = ticks(for: item, today: today)
        // Ein älteres iPhone schickt keine einzelnen Haken: dann nach dem Tag.
        let doneToday = item.todayTicks == nil ? item.lastDoneOn == today || !ticks.isEmpty : !ticks.isEmpty
        return ShownChore(
            item: item, isDone: false, isPending: pending,
            label: WatchChoreDay.Label(text: "Bei Bedarf", urgency: .upcoming, accessibilityText: "Bei Bedarf"),
            countsAsOpen: false, isDoneToday: doneToday, availableFrom: nil, ticks: ticks
        )
    }

    /// Die Haken von heute: laut iPhone und von dieser Uhr bestätigt, ohne
    /// zurückgenommene, der neueste zuerst.
    private func ticks(for item: WatchChoreItem, today: String) -> [WatchChoreTick] {
        WatchChoreTick.shown(
            known: item.todayTicks ?? [], own: confirmedTicks[item.id] ?? [], undone: undoneTicks, today: today
        )
    }

    /// Das Zurücknehmen dieses Hakens wartet noch aufs iPhone.
    func isUndoing(_ tick: WatchChoreTick) -> Bool {
        undoQueue.contains { $0.id == tick.id }
    }

    /// Kreis oder Knopf eines Hakens angetippt: beim eigenen erst fragen, sonst
    /// sagen, warum es nicht geht.
    func askUndo(_ tick: WatchChoreTick, of chore: ShownChore) {
        if tick.canUndo, !isUndoing(tick) {
            askingUndo = ChoreUndoQuestion(tick: tick, taskID: chore.id, title: chore.item.title)
        } else if isUndoing(tick) {
            refuse("Das iPhone nimmt den Haken gerade zurück.")
        } else if tick.name != "Du" {
            refuse("Zurücknehmen kann nur, wer abgehakt hat.")
        } else {
            refuse("Zurücknehmen geht nur in den ersten 48 Stunden.")
        }
    }

    /// Nimmt einen eigenen Haken zurück. Erst die Antwort des iPhones nimmt ihn
    /// aus „Erledigt heute“; bis dahin zeigt die Zeile, dass es wartet.
    func undo(_ question: ChoreUndoQuestion) {
        guard question.tick.canUndo, !isUndoing(question.tick) else { return }
        undoQueue.append(PendingChoreUndo(
            undo: WatchChoreUndo(id: question.tick.id, taskID: question.taskID), title: question.title, sentAt: nil,
            firstSentAt: .now
        ))
        persistChores()
        WKInterfaceDevice.current().play(.click)
        flush()
        #if DEBUG
        answerInDemo(WatchChoreUndoReply(id: question.tick.id, outcome: .done))
        #endif
    }

    /// Eben von hier abgehakt und bestätigt: Der Kreis nimmt ohne Rückfrage zurück.
    func canUndoRecent(_ chore: ShownChore) -> Bool {
        recentCompletions[chore.id] != nil
    }

    /// Das schnelle Zurücknehmen dieser Aufgabe wartet noch aufs iPhone.
    func isUndoingRecent(_ chore: ShownChore) -> Bool {
        guard let id = recentCompletions[chore.id] else { return false }
        return undoQueue.contains { $0.id == id }
    }

    /// Versehentlich abgehakt und die Zeile steht noch: zurücknehmen ohne
    /// Rückfrage, wie in Apples Erinnerungen. Sonst geht es nur über
    /// „Erledigt heute“ (mit Rückfrage).
    func undoRecent(_ chore: ShownChore) {
        guard let id = recentCompletions[chore.id], !undoQueue.contains(where: { $0.id == id }) else { return }
        undoQueue.append(PendingChoreUndo(
            undo: WatchChoreUndo(id: id, taskID: chore.id), title: chore.item.title, sentAt: nil, firstSentAt: .now
        ))
        persistChores()
        WKInterfaceDevice.current().play(.click)
        flush()
        #if DEBUG
        answerInDemo(WatchChoreUndoReply(id: id, outcome: .done))
        #endif
    }

    /// Antwort des iPhones auf ein Zurücknehmen.
    func handle(_ reply: WatchChoreUndoReply) {
        let pending = undoQueue.first { $0.id == reply.id }
        undoQueue.removeAll { $0.id == reply.id }
        switch reply.outcome {
        case .done:
            recentCompletions = recentCompletions.filter { $0.value != reply.id }
            undoneTicks.insert(reply.id)
            for (task, ticks) in confirmedTicks {
                confirmedTicks[task] = ticks.filter { $0.id != reply.id }
            }
            // Andere Arten: Der bestätigte Haken der Runde gilt nicht mehr.
            if let task = pending?.undo.taskID { confirmedChores[task] = nil }
            if pending != nil { WKInterfaceDevice.current().play(.success) }
        case .failed:
            guard let pending else { break }
            notice = "„\(pending.title)“: \(reply.message ?? "Das hat nicht geklappt.")"
            WKInterfaceDevice.current().play(.failure)
        }
        persistChores()
    }

    /// Abhaken mit Punkten. Gespeichert ist es erst, wenn das iPhone es
    /// bestätigt; bis dahin zeigt die Zeile „Wartet aufs iPhone“. Was schon
    /// erledigt oder noch nicht dran ist, sagt die Zeile selbst; ein Tippen
    /// darauf gibt nur eine kurze Haptik.
    func complete(_ chore: ShownChore, now: Date = .now) {
        let item = chore.item
        guard !chore.isPending else { return }
        let today = PlainDay.string(from: now)
        if chore.isOnDemand {
            // Solange ein Haken aufs iPhone wartet, zählt kein zweiter Tipp.
            guard !choreQueue.contains(where: { $0.request.taskID == item.id }) else { return }
            // Ein neuer Versuch nach einem Verbindungsfehler nimmt dieselbe ID,
            // bis ein neuer Haken (von irgendwem) dazukommt.
            let key = "\(item.id.uuidString)/\(item.nextDue)/\(item.lastDoneAt?.timeIntervalSince1970 ?? 0)"
            let id = retryIDs[key] ?? UUID()
            retryIDs[key] = id
            let request = WatchChoreRequest(id: id, taskID: item.id, expectedDue: item.nextDue, doneOn: today)
            choreQueue.append(PendingChore(request: request, title: item.title, sentAt: nil, firstSentAt: now))
            persistChores()
            WKInterfaceDevice.current().play(.click)
            flush()
            #if DEBUG
            answerInDemo(WatchChoreReply(request: request, outcome: .done))
            #endif
            return
        }
        guard !chore.isDone, !chore.isDoneToday, today >= item.earliest else {
            // Sonst wüsste man nicht, warum nichts passiert.
            if let from = chore.availableFrom {
                refuse("„\(item.title)“ lässt sich erst \(from) abhaken.")
            } else if chore.isDoneToday {
                refuse("„\(item.title)“ ist heute schon erledigt.")
            } else if item.isOnce {
                refuse("„\(item.title)“ ist schon erledigt.")
            } else {
                refuse("„\(item.title)“ ist für diesen Zeitraum schon erledigt.")
            }
            return
        }
        let key = "\(item.id.uuidString)/\(item.nextDue)"
        let id = retryIDs[key] ?? UUID()
        retryIDs[key] = id
        let request = WatchChoreRequest(id: id, taskID: item.id, expectedDue: item.nextDue, doneOn: today)
        choreQueue.removeAll { $0.request.taskID == item.id }
        choreQueue.append(PendingChore(request: request, title: item.title, sentAt: nil, firstSentAt: now))
        persistChores()
        WKInterfaceDevice.current().play(.click)
        flush()
        #if DEBUG
        answerInDemo(WatchChoreReply(request: request, outcome: .done))
        #endif
    }

    #if DEBUG
    /// Demo ohne iPhone: Nach kurzer Zeit antwortet „das iPhone“ mit gespeichert.
    private func answerInDemo(_ reply: WatchChoreReply) {
        guard WatchChoreDemo.isRequested else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.8))
            handle(reply)
        }
    }

    private func answerInDemo(_ reply: WatchChoreUndoReply) {
        guard WatchChoreDemo.isRequested else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.8))
            handle(reply)
        }
    }
    #endif

    /// Antippen ohne Wirkung: kurze Haptik und ein Satz, warum.
    func refuse(_ reason: String) {
        WKInterfaceDevice.current().play(.directionDown)
        notice = reason
    }

    /// Antwort des iPhones. Nur „gespeichert“ hakt ab; sonst bleibt die Aufgabe
    /// offen und die Uhr sagt, warum.
    func handle(_ reply: WatchChoreReply) {
        let pending = choreQueue.first { $0.id == reply.id }
        // Doppelt zugestellt (Nachricht und User Info) oder schon durch den
        // Stand bestätigt: nichts mehr zu tun, keine Meldung.
        if pending == nil, waiting.answered.contains(reply.id) { return }
        waiting.markAnswered(reply.id)
        choreQueue.removeAll { $0.id == reply.id }
        let key = "\(reply.taskID.uuidString)/\(reply.expectedDue)"
        switch reply.outcome {
        case .done:
            retryIDs[key] = nil
            retryIDs = retryIDs.filter { $0.value != reply.id }
            if reply.expectedDue == WatchChoreItem.onDemandDue {
                // Die ID der Anfrage ist die ID der Erledigung: So lässt sich
                // der Haken gleich zurücknehmen, auch bevor der Stand ihn kennt.
                let points = state?.todos.flatMap { $0.chores ?? [] }.first { $0.id == reply.taskID }?.points ?? 0
                if !(confirmedTicks[reply.taskID] ?? []).contains(where: { $0.id == reply.id }) {
                    confirmedTicks[reply.taskID, default: []].append(
                        WatchChoreTick(id: reply.id, at: .now, name: "Du", points: points, canUndo: true)
                    )
                }
            } else {
                confirmedChores[reply.taskID] = reply.expectedDue
            }
            if pending != nil {
                recentCompletions[reply.taskID] = reply.id
                justConfirmed = reply.taskID
                WKInterfaceDevice.current().play(.success)
            } else if let title = state?.todos.flatMap({ $0.chores ?? [] }).first(where: { $0.id == reply.taskID })?.title {
                // Nach einer Fehlermeldung kam dieselbe Anfrage doch noch durch.
                notice = "„\(title)“ ist doch gespeichert."
            }
        case .failed:
            // Eine zweite Antwort auf dieselbe Anfrage ändert nichts mehr.
            guard let pending else { break }
            if !reply.keepsID {
                retryIDs[key] = nil
                retryIDs = retryIDs.filter { $0.value != reply.id }
            }
            let message = reply.message ?? "Das hat nicht geklappt."
            notice = "„\(pending.title)“: \(message)"
            WKInterfaceDevice.current().play(.failure)
        }
        persistChores()
    }

    /// Wartet ein Haken länger, als der Server ihn annimmt, gilt er als nicht
    /// übertragen: Die Uhr sagt es und nimmt ihn aus der Übertragung.
    private func expireChores(now: Date) {
        let today = PlainDay.string(from: now)
        let expired = choreQueue.filter { $0.request.isExpired(today: today) }
        guard !expired.isEmpty else { return }
        let ids = Set(expired.map(\.id))
        choreQueue.removeAll { ids.contains($0.id) }
        for entry in expired {
            retryIDs["\(entry.request.taskID.uuidString)/\(entry.request.expectedDue)"] = nil
            retryIDs = retryIDs.filter { $0.value != entry.id }
        }
        if WCSession.isSupported() {
            for transfer in WCSession.default.outstandingUserInfoTransfers {
                if let request = WatchListMessage.choreRequest(from: transfer.userInfo), ids.contains(request.id) {
                    transfer.cancel()
                }
            }
        }
        let titles = expired.map { "„\($0.title)“" }.joined(separator: ", ")
        notice = "\(titles) nicht gespeichert: Das iPhone war zu lange nicht erreichbar."
        persistChores()
    }

    /// Keine Antwort und kein Stand, der es zeigt: Die Zeile wartet nicht
    /// ewig. Die ID für einen neuen Versuch bleibt, damit nichts doppelt zählt;
    /// kommt die Antwort doch noch, sagt die Uhr es.
    private func giveUpWaiting(now: Date) {
        let late = waiting.giveUp(now: now)
        guard !late.isEmpty else { return }
        let titles = late.map { "„\($0)“" }.joined(separator: ", ")
        notice = "\(titles): Keine Antwort vom iPhone. Ob es gezählt hat, siehst du in der App auf dem iPhone."
        persistChores()
    }

    private func persistChores() {
        WatchDefaults.save(choreQueue, key: Self.choreQueueKey)
        WatchDefaults.save(confirmedChores, key: Self.choreConfirmedKey)
        WatchDefaults.save(retryIDs, key: Self.choreRetryKey)
        WatchDefaults.save(confirmedTicks, key: Self.onDemandTicksKey)
        WatchDefaults.save(undoQueue, key: Self.choreUndoQueueKey)
        WatchDefaults.save(undoneTicks, key: Self.choreUndoneKey)
        WatchDefaults.save(waiting.answered, key: Self.choreAnsweredKey)
    }

    // MARK: - Abhaken

    func toggle(_ item: WatchListItem, kind: WatchListKind) {
        let request = WatchListToggle(kind: kind, itemID: item.id, isDone: !item.isDone, changedAt: .now)
        queue.removeAll { $0.request.itemID == item.id }
        queue.append(PendingListToggle(request: request, sentAt: nil))
        persistQueue()
        WKInterfaceDevice.current().play(.click)
        flush()
    }

    /// Etwas wartet noch aufs iPhone.
    var hasWaiting: Bool {
        !queue.isEmpty || !choreQueue.isEmpty || !undoQueue.isEmpty
    }

    /// Beendet zu lange wartende Zeilen und schickt, was fällig ist.
    /// `resendingAll`: Das iPhone ist gerade wieder erreichbar, alles Offene geht sofort raus.
    func flush(now: Date = .now, resendingAll: Bool = false) {
        expireChores(now: now)
        giveUpWaiting(now: now)
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let reachable = WCSession.default.isReachable
        WatchOutbox.send(&queue, now: now, reachable: reachable, isDue: resendingAll ? { _ in true } : nil, userInfo: {
            try WatchListMessage.userInfo(for: $0.request)
        }, deliver: WCSession.default.deliver)
        persistQueue()
        WatchOutbox.send(&choreQueue, now: now, reachable: reachable, isDue: resendingAll ? { _ in true } : nil, userInfo: {
            try WatchListMessage.userInfo(for: $0.request)
        }, deliver: WCSession.default.deliver)
        WatchOutbox.send(&undoQueue, now: now, reachable: reachable, isDue: resendingAll ? { _ in true } : nil, userInfo: {
            try WatchListMessage.userInfo(for: $0.undo)
        }, deliver: WCSession.default.deliver)
        persistChores()
    }

    // MARK: - Stand vom iPhone

    /// Ein neuer Stand ersetzt den alten. Was er schon zeigt, ist bestätigt;
    /// Einträge, die es nicht mehr gibt, auch.
    func apply(state received: WatchListState) {
        state = received
        // Auch verworfene Haken enden: Dann gilt wieder der Stand des iPhones.
        queue.removeAll { received.settles($0.request) }
        WatchDefaults.save(received, key: Self.stateKey)
        persistQueue()
        var waiting = self.waiting
        waiting.apply(chores: received.todos.flatMap { $0.chores ?? [] }, today: PlainDay.string(from: .now))
        self.waiting = waiting
        persistChores()
    }

    private func persistQueue() {
        WatchDefaults.save(queue, key: Self.queueKey)
    }
}
