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

/// Ein Haken mit Punkten, auf dessen Antwort die Uhr noch wartet.
struct PendingChore: Codable, Equatable, Identifiable, WatchPending {
    var request: WatchChoreRequest
    var title: String
    var sentAt: Date?

    var id: UUID { request.id }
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
    /// Bei Bedarf, gerade erst abgehakt: ab wann es wieder geht (30 Minuten
    /// nach dem letzten Haken). Nil, wenn es jetzt geht oder die Art anders ist.
    var againAt: Date?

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
    private static let onDemandConfirmedKey = "watch.onDemandConfirmed"

    private(set) var queue: [PendingListToggle] = []
    private(set) var state: WatchListState?
    /// Haken mit Punkten ohne Antwort des iPhones. Sie zählen erst, wenn es sie bestätigt.
    private(set) var choreQueue: [PendingChore] = []
    /// Bestätigte Haken je Aufgabe (Fälligkeit), bis der Stand des iPhones sie zeigt.
    private(set) var confirmedChores: [UUID: String] = [:]
    /// "Aufgabe/Fälligkeit" zur ID nach einem Verbindungsfehler: Ein neuer
    /// Versuch derselben Runde nimmt dieselbe ID, damit nichts doppelt zählt.
    private var retryIDs: [String: UUID] = [:]
    /// Bei Bedarf: Zeitpunkt des letzten bestätigten Hakens dieser Uhr je
    /// Aufgabe, bis der Stand des iPhones ihn kennt (für „wieder ab“).
    private(set) var confirmedOnDemand: [UUID: Date] = [:]
    /// Meldung für die Ansicht, nur bei echten Fehlern (nicht gespeichert …).
    var notice: String?
    /// Gerade vom iPhone bestätigt: Die Zeile zeigt kurz die Punkte.
    var justConfirmed: UUID?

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
        confirmedOnDemand = WatchDefaults.load([UUID: Date].self, key: Self.onDemandConfirmedKey) ?? [:]
        #if DEBUG
        if WatchChoreDemo.isRequested {
            state = WatchChoreDemo.state()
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

    // MARK: - Aufgaben mit Punkten

    /// Fällige und überfällige zuerst (wie vom iPhone sortiert, aber nach dem
    /// Datum der Uhr neu bewertet), dann kommende, abgehakte zuletzt.
    func chores(in group: WatchListGroup, now: Date = .now) -> [ShownChore] {
        let today = WatchChoreDay.string(from: now)
        let shown = (group.chores ?? []).map { item in
            if item.isOnDemand { return onDemandChore(item, today: today, now: now) }
            let done = item.isDone || confirmedChores[item.id] == item.nextDue
            let pending = !done && choreQueue.contains { $0.request.taskID == item.id && $0.request.expectedDue == item.nextDue }
            let open = !done && WatchChoreDay.isDue(item.nextDue, today: today)
            let doneToday = item.lastDoneOn == today || confirmedChores[item.id] == item.nextDue
            let locked = !done && !pending && today < item.earliest
            // x-mal pro Woche/Monat: statt der Fälligkeit der Stand im Zeitraum.
            let label = item.progress.map { progress in
                WatchChoreDay.Label(
                    text: progress, urgency: open ? .today : .upcoming,
                    accessibilityText: open ? "\(progress), wird knapp" : progress
                )
            } ?? WatchChoreDay.label(nextDue: item.nextDue, today: today)
            return ShownChore(
                item: item, isDone: done, isPending: pending, label: label, countsAsOpen: open,
                isDoneToday: doneToday && !pending,
                availableFrom: locked ? WatchChoreDay.shortPhrase(item.earliest, today: today) : nil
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
    /// von dieser Uhr bestätigt. 30 Minuten nach dem letzten Haken wieder.
    private func onDemandChore(_ item: WatchChoreItem, today: String, now: Date) -> ShownChore {
        let pending = choreQueue.contains { $0.request.taskID == item.id }
        let confirmed = confirmedOnDemand[item.id]
        let cooldown = TimeInterval(30 * 60)
        let again = [item.availableAt, confirmed.map { $0.addingTimeInterval(cooldown) }].compactMap(\.self).max()
        let doneToday = item.lastDoneOn == today || confirmed.map { WatchChoreDay.string(from: $0) == today } == true
        return ShownChore(
            item: item, isDone: false, isPending: pending,
            label: WatchChoreDay.Label(text: "Bei Bedarf", urgency: .upcoming, accessibilityText: "Bei Bedarf"),
            countsAsOpen: false, isDoneToday: doneToday && !pending, availableFrom: nil,
            againAt: again.flatMap { $0 > now ? $0 : nil }
        )
    }

    /// Abhaken mit Punkten. Gespeichert ist es erst, wenn das iPhone es
    /// bestätigt; bis dahin zeigt die Zeile „Wartet aufs iPhone“. Was schon
    /// erledigt oder noch nicht dran ist, sagt die Zeile selbst; ein Tippen
    /// darauf gibt nur eine kurze Haptik.
    func complete(_ chore: ShownChore, now: Date = .now) {
        let item = chore.item
        guard !chore.isPending else { return }
        let today = WatchChoreDay.string(from: now)
        if chore.isOnDemand {
            // Gerade erst abgehakt: Die Zeile sagt „wieder ab …“.
            if let again = chore.againAt, again > now {
                WKInterfaceDevice.current().play(.directionDown)
                return
            }
            // Ein neuer Versuch nach einem Verbindungsfehler nimmt dieselbe ID,
            // bis ein neuer Haken (von irgendwem) dazukommt.
            let key = "\(item.id.uuidString)/\(item.nextDue)/\(item.availableAt?.timeIntervalSince1970 ?? 0)"
            let id = retryIDs[key] ?? UUID()
            retryIDs[key] = id
            let request = WatchChoreRequest(
                id: id, taskID: item.id, expectedDue: item.nextDue, doneOn: today, tappedAt: now
            )
            choreQueue.removeAll { $0.request.taskID == item.id }
            choreQueue.append(PendingChore(request: request, title: item.title, sentAt: nil))
            persistChores()
            WKInterfaceDevice.current().play(.click)
            flush()
            return
        }
        guard !chore.isDone, !chore.isDoneToday, today >= item.earliest else {
            WKInterfaceDevice.current().play(.directionDown)
            return
        }
        let key = "\(item.id.uuidString)/\(item.nextDue)"
        let id = retryIDs[key] ?? UUID()
        retryIDs[key] = id
        let request = WatchChoreRequest(id: id, taskID: item.id, expectedDue: item.nextDue, doneOn: today)
        choreQueue.removeAll { $0.request.taskID == item.id }
        choreQueue.append(PendingChore(request: request, title: item.title, sentAt: nil))
        persistChores()
        WKInterfaceDevice.current().play(.click)
        flush()
    }

    /// Antippen ohne Wirkung (schon erledigt): nur eine kurze Haptik.
    func refuse() {
        WKInterfaceDevice.current().play(.directionDown)
    }

    /// Antwort des iPhones. Nur „gespeichert“ hakt ab; sonst bleibt die Aufgabe
    /// offen und die Uhr sagt, warum.
    func handle(_ reply: WatchChoreReply) {
        let pending = choreQueue.first { $0.id == reply.id }
        choreQueue.removeAll { $0.id == reply.id }
        let key = "\(reply.taskID.uuidString)/\(reply.expectedDue)"
        switch reply.outcome {
        case .done:
            retryIDs[key] = nil
            retryIDs = retryIDs.filter { $0.value != reply.id }
            if reply.expectedDue == WatchChoreItem.onDemandDue {
                confirmedOnDemand[reply.taskID] = .now
            } else {
                confirmedChores[reply.taskID] = reply.expectedDue
            }
            if pending != nil {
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
        let today = WatchChoreDay.string(from: now)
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

    private func persistChores() {
        WatchDefaults.save(choreQueue, key: Self.choreQueueKey)
        WatchDefaults.save(confirmedChores, key: Self.choreConfirmedKey)
        WatchDefaults.save(retryIDs, key: Self.choreRetryKey)
        WatchDefaults.save(confirmedOnDemand, key: Self.onDemandConfirmedKey)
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

    func flush() {
        let now = Date()
        expireChores(now: now)
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        WatchOutbox.send(&queue, now: now, userInfo: {
            try WatchListMessage.userInfo(for: $0.request)
        }, deliver: WCSession.default.deliver)
        persistQueue()
        WatchOutbox.send(&choreQueue, now: now, userInfo: {
            try WatchListMessage.userInfo(for: $0.request)
        }, deliver: WCSession.default.deliver)
        persistChores()
    }

    // MARK: - Stand vom iPhone

    /// Ein neuer Stand ersetzt den alten. Was er schon zeigt, ist bestätigt;
    /// Einträge, die es nicht mehr gibt, auch.
    func apply(state received: WatchListState) {
        state = received
        let all = (received.shopping + received.todos).flatMap(\.items)
        queue.removeAll { pending in
            guard let item = all.first(where: { $0.id == pending.request.itemID }) else { return true }
            return item.isDone == pending.request.isDone
        }
        WatchDefaults.save(received, key: Self.stateKey)
        persistQueue()
        // Bestätigte Haken braucht es nicht mehr, sobald der Stand sie zeigt
        // oder die Fälligkeit weiter ist.
        let chores = received.todos.flatMap { $0.chores ?? [] }
        confirmedChores = confirmedChores.filter { task, due in
            guard let item = chores.first(where: { $0.id == task }) else { return false }
            return item.nextDue == due && !item.isDone
        }
        // Bei Bedarf: nur für heute und solange die Aufgabe noch da ist.
        let today = WatchChoreDay.string(from: .now)
        confirmedOnDemand = confirmedOnDemand.filter { task, at in
            chores.contains { $0.id == task && $0.isOnDemand } && WatchChoreDay.string(from: at) == today
        }
        persistChores()
    }

    private func persistQueue() {
        WatchDefaults.save(queue, key: Self.queueKey)
    }
}
