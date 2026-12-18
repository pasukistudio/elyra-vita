import Foundation

// MARK: - Einkauf und Aufgaben auf der Uhr

/// Ein Artikel oder eine Aufgabe, so wie die Uhr sie zeigt.
nonisolated struct WatchListItem: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var title: String
    /// Menge oder Fälligkeit, wenn es etwas zu sagen gibt.
    var detail: String?
    var isDone: Bool
}

/// Eine Liste mit ihren Einträgen. Offene stehen vorn, erledigte danach.
nonisolated struct WatchListGroup: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var items: [WatchListItem]
    /// Aufgaben mit Punkten, getrennt von `items`: Eine ältere Uhr kennt das
    /// Feld nicht, zeigt sie also nicht und hakt sie nicht wie gewöhnliche
    /// Aufgaben ab. Fehlt bei einem älteren iPhone (nil).
    var chores: [WatchChoreItem]?

    init(id: UUID, name: String, items: [WatchListItem], chores: [WatchChoreItem]? = nil) {
        self.id = id
        self.name = name
        self.items = items
        self.chores = chores
    }
}

/// Eine wiederkehrende Aufgabe mit Punkten. Die Tage kommen als reines Datum
/// ("2026-12-19"), damit die Uhr „Heute“ und „überfällig“ selbst nach ihrem
/// Datum rechnet, auch wenn der Stand vom iPhone schon älter ist.
nonisolated struct WatchChoreItem: Codable, Equatable, Identifiable, Sendable {
    /// ID der Aufgabe.
    var id: UUID
    var title: String
    var nextDue: String
    /// Ab diesem Tag lässt der Server das Abhaken zu.
    var earliest: String
    var points: Int
    /// Für die aktuelle Fälligkeit schon abgehakt (bis der Abgleich die nächste bringt).
    var isDone: Bool
    /// Nur bei „x-mal pro Woche/Monat“: „1 von 2 diese Woche“. Eine ältere Uhr
    /// kennt das Feld nicht und zeigt `nextDue` (dann der Tag, ab dem es knapp
    /// wird). Fehlt bei einem älteren iPhone und bei anderen Aufgaben (nil).
    var progress: String?
    /// Nur bei einer Anzahl: "week" oder "month", für die Trennung „Diese
    /// Woche“ und „Diesen Monat“.
    var period: String?
    /// Tag des letzten Hakens ("2026-12-19"), für „Erledigt heute“ auf der Uhr,
    /// auch wenn die nächste Fälligkeit schon gesetzt ist. Fehlt bei einem
    /// älteren iPhone und wenn noch nie abgehakt wurde (nil).
    var lastDoneOn: String?
    /// Nur bei „bei Bedarf“: true. Dann steht in `nextDue` `onDemandDue`, damit
    /// eine ältere Uhr die Aufgabe nie als fällig oder überfällig zeigt; das
    /// iPhone nimmt für den Server den echten Beginn des Plans.
    var onDemand: Bool?
    /// Nur bei „bei Bedarf“: Zeitpunkt des letzten Hakens; nil ohne Haken. Die
    /// Uhr unterscheidet damit einen neuen Haken von einem neuen Versuch.
    var lastDoneAt: Date?
    /// Nur bei „bei Bedarf“: die Haken von heute, der neueste zuerst. Jeder
    /// steht unter „Erledigt heute“ als eigene Zeile. Fehlt bei einem älteren
    /// iPhone (nil).
    var todayTicks: [WatchChoreTick]?
    /// Nur bei „einmalig“: true. `nextDue` ist dann das Datum der Aufgabe oder
    /// ohne Datum `onDemandDue` (nie fällig, auch auf einer älteren Uhr); das
    /// iPhone nimmt für den Server den echten Beginn des Plans. Erledigte stehen
    /// nur am Tag des Hakens da.
    var once: Bool?

    /// `nextDue` einer Aufgabe „bei Bedarf“: weit in der Zukunft, nie fällig.
    static let onDemandDue = "9999-12-31"

    init(
        id: UUID, title: String, nextDue: String, earliest: String, points: Int, isDone: Bool,
        progress: String? = nil, period: String? = nil, lastDoneOn: String? = nil, onDemand: Bool? = nil,
        lastDoneAt: Date? = nil, todayTicks: [WatchChoreTick]? = nil, once: Bool? = nil
    ) {
        self.id = id
        self.title = title
        self.nextDue = nextDue
        self.earliest = earliest
        self.points = points
        self.isDone = isDone
        self.progress = progress
        self.period = period
        self.lastDoneOn = lastDoneOn
        self.onDemand = onDemand
        self.lastDoneAt = lastDoneAt
        self.todayTicks = todayTicks
        self.once = once
    }

    var isOnDemand: Bool { onDemand == true }
    var isOnce: Bool { once == true }
    /// Einmalig ohne Datum: nie fällig.
    var isUndatedOnce: Bool { isOnce && nextDue == Self.onDemandDue }
}

/// Reihenfolge unter „Erledigt heute“, gemeinsam für iPhone und Uhr: erst die
/// eigenen, dann die der anderen je Person nach Namen (wie die Rangliste),
/// jeweils der neueste zuerst.
nonisolated enum DoneTodayOrder {
    typealias Key = (isOwn: Bool, name: String, at: Date)

    static func precedes(_ left: Key, _ right: Key) -> Bool {
        if left.isOwn != right.isOwn { return left.isOwn }
        if left.name != right.name {
            return left.name.localizedStandardCompare(right.name) == .orderedAscending
        }
        return left.at > right.at
    }
}

/// Ein Haken von heute bei „bei Bedarf“: wann, von wem, ob die Uhr ihn
/// zurücknehmen darf (nur eigene, wie in der App).
nonisolated struct WatchChoreTick: Codable, Equatable, Identifiable, Sendable {
    /// ID der Erledigung.
    var id: UUID
    var at: Date
    /// „Du“ oder der Name im Haushalt.
    var name: String
    var points: Int
    var canUndo: Bool

    /// Reihenfolge unter „Erledigt heute“, wie auf dem iPhone (`DoneTodayOrder`).
    static func precedes(_ left: WatchChoreTick, _ right: WatchChoreTick) -> Bool {
        DoneTodayOrder.precedes(
            (isOwn: left.name == "Du", name: left.name, at: left.at),
            (isOwn: right.name == "Du", name: right.name, at: right.at)
        )
    }

    /// Die Haken von `today`: laut Stand des iPhones (`known`) und von dieser
    /// Uhr bestätigt (`own`), ohne zurückgenommene, der neueste zuerst. Auch
    /// die bekannten zählen nur an ihrem Tag: Nach Mitternacht stünden sonst
    /// die von gestern unter „Erledigt heute“, bis ein neuer Stand kommt.
    static func shown(
        known: [WatchChoreTick], own: [WatchChoreTick], undone: Set<UUID>, today: String,
        calendar: Calendar = .current
    ) -> [WatchChoreTick] {
        let ofToday = known.filter { PlainDay.string(from: $0.at, calendar: calendar) == today }
        let mine = own.filter { tick in
            PlainDay.string(from: tick.at, calendar: calendar) == today && !known.contains { $0.id == tick.id }
        }
        return (ofToday + mine)
            .filter { !undone.contains($0.id) }
            .sorted { $0.at > $1.at }
    }
}

/// Abschnitte der Aufgaben mit Punkten auf der Uhr: Heute, Diese Woche, Diesen
/// Monat, Einmalig, Bei Bedarf, Erledigt heute, Später. Eine Aufgabe „bei Bedarf“ steht
/// immer unter „Bei Bedarf“ und, wenn heute abgehakt, auch unter „Erledigt heute“. Allgemein gehalten, damit die Uhr ihre
/// angezeigten Zeilen (mit Warten und Bestätigung) einsortiert und Tests es
/// ohne Uhr prüfen.
nonisolated struct WatchChoreSections<Chore> {
    /// Heute oder früher fällig und offen (bei einer Anzahl: knapp).
    var due: [Chore] = []
    /// x-mal pro Woche, noch nicht knapp; erreichte zuletzt.
    var week: [Chore] = []
    /// x-mal pro Monat, noch nicht knapp; erreichte zuletzt.
    var month: [Chore] = []
    /// Einmalig ohne Datum, noch offen: nie fällig.
    var once: [Chore] = []
    /// Bei Bedarf: immer da, nie fällig.
    var onDemand: [Chore] = []
    /// Heute abgehakt, auch wenn die nächste Fälligkeit schon gesetzt ist.
    var doneToday: [Chore] = []
    /// Kommende Runden, abgehakte zuletzt.
    var later: [Chore] = []

    init(
        _ chores: [Chore], item: (Chore) -> WatchChoreItem, isDone: (Chore) -> Bool,
        isOpen: (Chore) -> Bool, isDoneToday: (Chore) -> Bool
    ) {
        var doneWeek: [Chore] = [], doneMonth: [Chore] = [], doneLater: [Chore] = []
        for chore in chores {
            let done = isDone(chore)
            if item(chore).isOnDemand {
                onDemand.append(chore)
                if isDoneToday(chore) { doneToday.append(chore) }
            } else if isDoneToday(chore) {
                doneToday.append(chore)
            } else if isOpen(chore), !done {
                due.append(chore)
            } else if item(chore).isUndatedOnce, !done {
                once.append(chore)
            } else if item(chore).period == "week" {
                if done { doneWeek.append(chore) } else { week.append(chore) }
            } else if item(chore).period == "month" {
                if done { doneMonth.append(chore) } else { month.append(chore) }
            } else if done {
                doneLater.append(chore)
            } else {
                later.append(chore)
            }
        }
        week += doneWeek
        month += doneMonth
        later += doneLater
    }
}

/// Wie in Apples Erinnerungen: Eine gerade abgehakte Zeile bleibt kurz, wo sie
/// war, und zeigt sich dort schon als erledigt. Erst danach rückt sie zu den
/// erledigten. In der Zeit nimmt ein zweiter Tipp auf den Kreis den Haken
/// zurück. Abgehakt ist sofort (gespeichert, gesendet, gezählt); nur die
/// Ansicht wartet.
///
/// Alle gehaltenen Zeilen rücken gemeinsam weiter: Jeder neue Haken verlängert
/// die Zeit, damit die Liste beim schnellen Abhaken nicht unter dem Finger
/// springt. `Place` merkt sich, wo die Zeile vor dem Haken stand (Abschnitt,
/// Platz in der Liste …).
nonisolated struct WatchCheckHold<Place> {
    /// So lange bleibt eine abgehakte Zeile stehen.
    static var duration: TimeInterval { 2 }
    /// So lange nach dem Weiterrücken zählt kein Tipp auf einen Kreis: Wer den
    /// Haken gerade zurücknehmen wollte, trifft sonst die nachgerückte Zeile.
    static var settleTime: TimeInterval { 0.5 }

    /// Gehaltene Zeilen und wo sie vor dem Haken standen.
    private(set) var places: [UUID: Place] = [:]
    /// Ab dann rücken alle gehaltenen Zeilen weiter. Nil: nichts gehalten.
    private(set) var until: Date?
    /// Wann zuletzt Zeilen weitergerückt sind.
    private(set) var movedAt: Date?

    init() {}

    var isEmpty: Bool { places.isEmpty }

    /// Zählt ein Tipp auf einen Kreis? Nicht gleich nach dem Weiterrücken.
    func acceptsTap(now: Date) -> Bool {
        guard let movedAt else { return true }
        return now.timeIntervalSince(movedAt) >= Self.settleTime
    }

    /// Wo die Zeile vor dem Haken stand, solange sie gehalten wird.
    func place(of id: UUID) -> Place? { places[id] }

    /// Gerade abgehakt: Die Zeile bleibt, wo sie war. Wird sie schon gehalten,
    /// bleibt der alte Platz; die Zeit beginnt für alle neu.
    mutating func hold(_ id: UUID, at place: Place, now: Date) {
        if places[id] == nil { places[id] = place }
        until = now.addingTimeInterval(Self.duration)
    }

    /// Die Zeit beginnt neu, etwa wenn das iPhone einen Haken bestätigt.
    mutating func extend(now: Date) {
        guard !places.isEmpty else { return }
        until = now.addingTimeInterval(Self.duration)
    }

    /// Haken zurückgenommen: Die Zeile ist wieder offen und steht ohnehin an
    /// ihrem Platz. Die Zeit der anderen läuft weiter.
    mutating func release(_ id: UUID) {
        places[id] = nil
        if places.isEmpty { until = nil }
    }

    /// Ansicht verlassen oder Uhr abgelegt: Alles rückt sofort an seinen Platz.
    mutating func releaseAll() {
        places = [:]
        until = nil
    }

    /// Zeit um: Alle gehaltenen Zeilen rücken weiter, außer denen in `keeping`
    /// (Haken mit Punkten, die noch aufs iPhone warten). Für die beginnt die
    /// Zeit neu. Gibt zurück, ob sich etwas geändert hat.
    @discardableResult
    mutating func expire(now: Date, keeping: Set<UUID> = []) -> Bool {
        guard let until, now >= until else { return false }
        let before = places.count
        places = places.filter { keeping.contains($0.key) }
        self.until = places.isEmpty ? nil : now.addingTimeInterval(Self.duration)
        guard places.count != before else { return false }
        movedAt = now
        return true
    }

    /// Wie die Zeile gezeigt wird: Gehalten und noch erledigt steht sie, wo sie
    /// vor dem Haken war. Hat der Stand vom iPhone den Haken inzwischen
    /// zurückgenommen, gilt wieder der aktuelle Stand.
    func placed<Row>(_ row: Row, id: UUID, isDone: Bool, place: (Row, Place) -> Row) -> Row {
        guard isDone, let held = places[id] else { return row }
        return place(row, held)
    }

    /// Offene Zeilen in ihrer Reihenfolge, gehaltene an ihrem alten Platz
    /// (`index`) dazwischen, dann die erledigten.
    func arranged<Row>(
        _ rows: [Row], id: (Row) -> UUID, isDone: (Row) -> Bool, index: (Place) -> Int
    ) -> [Row] {
        var open = rows.filter { !isDone($0) }
        let held = rows
            .compactMap { row in isDone(row) ? places[id(row)].map { (row: row, index: index($0)) } : nil }
            .sorted { $0.index < $1.index }
        for entry in held {
            open.insert(entry.row, at: min(max(entry.index, 0), open.count))
        }
        let done = rows.filter { isDone($0) && places[id($0)] == nil }
        return open + done
    }
}

/// Einkaufslisten und To-do-Listen vom iPhone.
nonisolated struct WatchListState: Codable, Equatable, Sendable {
    var shopping: [WatchListGroup]
    var todos: [WatchListGroup]
    /// Zuletzt bearbeitete Änderungen der Uhr (`WatchListToggle.id`), auch
    /// verworfene. Ohne sie bliebe ein verworfener Haken auf der Uhr stehen,
    /// denn der Stand zeigt dann nie den Wert der Uhr. Fehlt bei älteren iPhones.
    var handled: [UUID]?

    /// Eine wartende Änderung der Uhr ist erledigt: Das iPhone hat sie
    /// bearbeitet, der Stand zeigt ihren Wert, oder den Eintrag gibt es nicht mehr.
    func settles(_ toggle: WatchListToggle) -> Bool {
        if handled?.contains(toggle.id) == true { return true }
        guard let item = (shopping + todos).lazy.flatMap(\.items).first(where: { $0.id == toggle.itemID }) else {
            return true
        }
        return item.isDone == toggle.isDone
    }
}

nonisolated enum WatchListKind: String, Codable, Sendable {
    case shopping
    case todo
}

/// Abhaken oder Zurücknehmen. Ein Zustand und kein Zähler: doppelte
/// Zustellung ändert nichts.
nonisolated struct WatchListToggle: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var kind: WatchListKind
    var itemID: UUID
    var isDone: Bool
    /// Wann auf der Uhr getippt wurde. Optional, damit Nachrichten älterer
    /// Versionen ohne Zeitstempel weiter ankommen.
    var changedAt: Date?

    init(id: UUID = UUID(), kind: WatchListKind, itemID: UUID, isDone: Bool, changedAt: Date? = nil) {
        self.id = id
        self.kind = kind
        self.itemID = itemID
        self.isDone = isDone
        self.changedAt = changedAt
    }

    /// Ein spät zugestellter Haken überschreibt keine neuere Änderung am Eintrag.
    func isOutdated(comparedTo updatedAt: Date) -> Bool {
        guard let changedAt else { return false }
        return updatedAt > changedAt
    }
}

/// Abhaken einer Aufgabe mit Punkten. Die ID wird zur ID der Erledigung auf
/// dem Server: Doppelte Zustellung und ein neuer Versuch derselben Runde nach
/// einem Verbindungsfehler zählen nicht doppelt.
nonisolated struct WatchChoreRequest: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var taskID: UUID
    /// Fälligkeit, die die Uhr abhakt.
    var expectedDue: String
    /// Tag auf der Uhr beim Antippen. Der Server nimmt ihn nur bis zwei Tage zurück.
    var doneOn: String

    init(id: UUID = UUID(), taskID: UUID, expectedDue: String, doneOn: String) {
        self.id = id
        self.taskID = taskID
        self.expectedDue = expectedDue
        self.doneOn = doneOn
    }

    /// So viele Tage nach `doneOn` nimmt der Server den Haken noch an
    /// (`complete_task`: done_on >= current_date - 2).
    static let maxDelayDays = 2

    /// Zu alt für den Server: Die Uhr gibt den Haken auf und sagt es.
    func isExpired(today: String) -> Bool {
        (PlainDay.days(from: doneOn, to: today) ?? 0) > Self.maxDelayDays
    }
}

/// Einen eigenen Haken zurücknehmen (Uhr zum iPhone). `id` ist die ID der
/// Erledigung; doppelte Zustellung schadet nicht.
nonisolated struct WatchChoreUndo: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var taskID: UUID
}

/// Antwort des iPhones auf `WatchChoreUndo`.
nonisolated struct WatchChoreUndoReply: Codable, Equatable, Sendable {
    var id: UUID
    var outcome: WatchChoreReply.Outcome
    var message: String?
}

/// Antwort des iPhones: gespeichert oder nicht, mit kurzer Meldung.
nonisolated struct WatchChoreReply: Codable, Equatable, Sendable {
    enum Outcome: String, Codable, Sendable {
        case done
        case failed
    }

    var id: UUID
    var taskID: UUID
    var expectedDue: String
    var outcome: Outcome
    var message: String?
    /// Ohne Netz kann der Server den Haken trotzdem haben: Ein neuer Versuch
    /// derselben Runde nimmt dann dieselbe ID.
    var keepsID: Bool

    init(request: WatchChoreRequest, outcome: Outcome, message: String? = nil, keepsID: Bool = false) {
        id = request.id
        taskID = request.taskID
        expectedDue = request.expectedDue
        self.outcome = outcome
        self.message = message
        self.keepsID = keepsID
    }
}

nonisolated enum WatchListMessage {
    /// Schlüssel im User Info (Uhr zum iPhone).
    static let requestKey = "listToggle"
    /// Schlüssel im Application Context (iPhone zur Uhr).
    static let stateKey = "listState"
    /// Abhaken mit Punkten (Uhr zum iPhone) und die Antwort (iPhone zur Uhr).
    static let choreRequestKey = "choreRequest"
    static let choreReplyKey = "choreReply"

    static func userInfo(for request: WatchChoreRequest) throws -> [String: Any] {
        [choreRequestKey: try coding.encode(request)]
    }

    static func userInfo(for reply: WatchChoreReply) throws -> [String: Any] {
        [choreReplyKey: try coding.encode(reply)]
    }

    static func choreRequest(from userInfo: [String: Any]) -> WatchChoreRequest? {
        coding.decode(WatchChoreRequest.self, key: choreRequestKey, from: userInfo)
    }

    static func choreReply(from userInfo: [String: Any]) -> WatchChoreReply? {
        coding.decode(WatchChoreReply.self, key: choreReplyKey, from: userInfo)
    }

    /// Haken zurücknehmen (Uhr zum iPhone) und die Antwort (iPhone zur Uhr).
    static let choreUndoKey = "choreUndo"
    static let choreUndoReplyKey = "choreUndoReply"

    static func userInfo(for undo: WatchChoreUndo) throws -> [String: Any] {
        [choreUndoKey: try coding.encode(undo)]
    }

    static func userInfo(for reply: WatchChoreUndoReply) throws -> [String: Any] {
        [choreUndoReplyKey: try coding.encode(reply)]
    }

    static func choreUndo(from userInfo: [String: Any]) -> WatchChoreUndo? {
        coding.decode(WatchChoreUndo.self, key: choreUndoKey, from: userInfo)
    }

    static func choreUndoReply(from userInfo: [String: Any]) -> WatchChoreUndoReply? {
        coding.decode(WatchChoreUndoReply.self, key: choreUndoReplyKey, from: userInfo)
    }

    static func userInfo(for request: WatchListToggle) throws -> [String: Any] {
        [requestKey: try coding.encode(request)]
    }

    static func context(for state: WatchListState) throws -> [String: Any] {
        [stateKey: try coding.encode(state)]
    }

    static func request(from userInfo: [String: Any]) -> WatchListToggle? {
        coding.decode(WatchListToggle.self, key: requestKey, from: userInfo)
    }

    static func state(from context: [String: Any]) -> WatchListState? {
        coding.decode(WatchListState.self, key: stateKey, from: context)
    }

    /// Datumsformat dieser Nachrichten; nicht ändern (siehe `WatchCoding`).
    private static let coding = WatchCoding.plain
}

// MARK: - Tage und Fälligkeit

/// Die kurze Fälligkeit für die Uhr („Heute“, „Fr“, „12. Dez.“). Die Tage
/// selbst ("2026-12-19") rechnet `PlainDay`, ohne Uhrzeit.
nonisolated enum WatchChoreDay {
    enum Urgency: Equatable, Sendable {
        case overdue
        case today
        case upcoming
    }

    struct Label: Equatable, Sendable {
        let text: String
        let urgency: Urgency
        let accessibilityText: String
    }

    /// Fällig heute oder früher: zählt als offen.
    static func isDue(_ nextDue: String, today: String) -> Bool {
        nextDue <= today
    }

    static func label(nextDue: String, today: String) -> Label {
        guard let offset = PlainDay.days(from: today, to: nextDue), let due = date(nextDue) else {
            return Label(text: nextDue, urgency: .upcoming, accessibilityText: "Fällig am \(nextDue)")
        }
        switch offset {
        case ..<(-1):
            return Label(text: due.formatted(style(.abbreviated)), urgency: .overdue,
                         accessibilityText: "Überfällig seit \(due.formatted(style(.wide)))")
        case -1:
            return Label(text: "Gestern", urgency: .overdue, accessibilityText: "Überfällig seit gestern")
        case 0:
            return Label(text: "Heute", urgency: .today, accessibilityText: "Fällig heute")
        case 1:
            return Label(text: "Morgen", urgency: .upcoming, accessibilityText: "Fällig morgen")
        case 2 ... 6:
            return Label(text: weekday(due, wide: false), urgency: .upcoming,
                         accessibilityText: "Fällig am \(weekday(due, wide: true))")
        default:
            return Label(text: due.formatted(style(.abbreviated)), urgency: .upcoming,
                         accessibilityText: "Fällig am \(due.formatted(style(.wide)))")
        }
    }

    /// „morgen“, „Freitag“ oder „19. Dez.“ für „Abhaken geht ab …“.
    static func phrase(_ day: String, today: String) -> String {
        guard let offset = PlainDay.days(from: today, to: day), let date = date(day) else { return day }
        switch offset {
        case ...0: return "heute"
        case 1: return "morgen"
        case 2 ... 6: return weekday(date, wide: true)
        default: return date.formatted(style(.abbreviated))
        }
    }

    /// Kurz für die Zeile: „ab morgen“, „ab Sa“, „ab 19. Dez.“.
    static func shortPhrase(_ day: String, today: String) -> String {
        guard let offset = PlainDay.days(from: today, to: day), let date = date(day) else { return "ab \(day)" }
        switch offset {
        case ...0: return "ab heute"
        case 1: return "ab morgen"
        case 2 ... 6: return "ab \(weekday(date, wide: false))"
        default: return "ab \(date.formatted(style(.abbreviated)))"
        }
    }

    private static func date(_ string: String) -> Date? {
        PlainDay.date(from: string, calendar: utc)
    }

    private static func style(_ month: Date.FormatStyle.Symbol.Month) -> Date.FormatStyle {
        var style = Date.FormatStyle.dateTime.day().month(month).locale(locale)
        style.calendar = utc
        style.timeZone = utc.timeZone
        return style
    }

    private static func weekday(_ date: Date, wide: Bool) -> String {
        var style = Date.FormatStyle.dateTime.weekday(wide ? .wide : .abbreviated).locale(locale)
        style.calendar = utc
        style.timeZone = utc.timeZone
        return date.formatted(style).replacingOccurrences(of: ".", with: "")
    }

    private static let locale = Locale(identifier: "de_DE")

    private static var utc: Calendar { PlainDay.utc }
}

// MARK: - Warten auf das iPhone (Uhr)

/// Ein Haken mit Punkten, auf dessen Antwort die Uhr noch wartet.
nonisolated struct PendingChore: Codable, Equatable, Identifiable, WatchPending, Sendable {
    var request: WatchChoreRequest
    var title: String
    var sentAt: Date?
    /// Erstes Senden. Fehlt bei Einträgen älterer Uhr-Versionen.
    var firstSentAt: Date?

    var id: UUID { request.id }
}

/// Ein Zurücknehmen, auf dessen Antwort die Uhr noch wartet.
nonisolated struct PendingChoreUndo: Codable, Equatable, Identifiable, WatchPending, Sendable {
    var undo: WatchChoreUndo
    var title: String
    var sentAt: Date?
    /// Erstes Senden. Fehlt bei Einträgen älterer Uhr-Versionen.
    var firstSentAt: Date?

    var id: UUID { undo.id }
}

/// Was die Uhr zu Aufgaben mit Punkten noch vom iPhone erwartet und was es
/// schon bestätigt hat. Ohne WatchConnectivity, damit es sich auf dem iPhone
/// testen lässt; gespeichert und gesendet wird in `WatchListStore`.
nonisolated struct WatchChoreWaiting: Equatable, Sendable {
    /// Haken ohne Antwort des iPhones: Die Zeile zeigt „Wartet aufs iPhone“.
    var chores: [PendingChore] = []
    /// Bestätigte Haken je Aufgabe (Fälligkeit), bis der Stand sie zeigt.
    var confirmedChores: [UUID: String] = [:]
    /// Bei Bedarf: bestätigte Haken dieser Uhr, bis der Stand sie kennt.
    var confirmedTicks: [UUID: [WatchChoreTick]] = [:]
    /// Zurücknehmen ohne Antwort des iPhones.
    var undos: [PendingChoreUndo] = []
    /// Zurückgenommene Haken, bis der Stand sie nicht mehr zeigt.
    var undoneTicks: Set<UUID> = []
    /// Zuletzt beantwortete oder durch den Stand bestätigte Anfragen: Eine
    /// zweite Antwort darauf (Nachricht und User Info) ändert nichts mehr.
    var answered: [UUID] = []

    /// So lange wartet eine Zeile höchstens auf Antwort oder Stand, dann sagt
    /// die Uhr es (das iPhone antwortet normalerweise in Sekunden).
    static let answerTimeout: TimeInterval = 15 * 60

    /// Eine Anfrage ist erledigt: Spätere Antworten darauf sind doppelt.
    mutating func markAnswered(_ id: UUID) {
        answered.removeAll { $0 == id }
        answered.append(id)
        if answered.count > 100 { answered.removeFirst(answered.count - 100) }
    }

    /// Ältere Einträge kennen das erste Senden nicht: ab jetzt gezählt, damit
    /// auch schon hängende Zeilen nach dem Update enden.
    mutating func fillFirstSent(now: Date) {
        for index in chores.indices where chores[index].firstSentAt == nil {
            chores[index].firstSentAt = now
        }
        for index in undos.indices where undos[index].firstSentAt == nil {
            undos[index].firstSentAt = now
        }
    }

    /// Zu lange ohne Antwort und ohne Bestätigung im Stand: Die Zeile endet.
    /// Liefert die Titel für die Meldung. Die ID für einen neuen Versuch bleibt
    /// (siehe `WatchListStore`), damit nichts doppelt zählt.
    mutating func giveUp(now: Date) -> [String] {
        func overdue(_ first: Date?) -> Bool {
            first.map { now.timeIntervalSince($0) >= Self.answerTimeout } ?? false
        }
        let late = chores.filter { overdue($0.firstSentAt) }.map(\.title)
            + undos.filter { overdue($0.firstSentAt) }.map(\.title)
        chores.removeAll { overdue($0.firstSentAt) }
        undos.removeAll { overdue($0.firstSentAt) }
        return late
    }

    /// Ein neuer Stand vom iPhone. Er beendet Warten, das er schon beantwortet:
    /// Die ID eines Hakens ist die ID der Erledigung, also zeigt der Stand ihn
    /// unter den Haken von heute, sobald der Server ihn hat. Das braucht vor
    /// allem „bei Bedarf“, denn dort ändert sich die Fälligkeit nie.
    mutating func apply(chores items: [WatchChoreItem], today: String) {
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var settled: [UUID] = []
        chores.removeAll { pending in
            // Die Aufgabe gibt es nicht mehr: Es bleibt nichts zu zeigen.
            guard let item = byID[pending.request.taskID] else { return true }
            let shown = (item.todayTicks ?? []).contains { $0.id == pending.id }
            // Andere Arten: Der Stand ist schon bei einer anderen Runde.
            let moved = !item.isOnDemand && (item.isDone || item.nextDue != pending.request.expectedDue)
            if shown { settled.append(pending.id) }
            return shown || moved
        }
        settled.forEach { markAnswered($0) }
        // Zurücknehmen: erledigt, sobald der Stand den Haken nicht mehr zeigt
        // (ein nur hier bestätigter Haken wartet, bis der Stand ihn kennt).
        let ownTicks = Set(confirmedTicks.values.flatMap { $0 }.map(\.id))
        undos.removeAll { pending in
            guard let item = byID[pending.undo.taskID] else { return true }
            guard let ticks = item.todayTicks else { return false }
            return !ticks.contains { $0.id == pending.id } && !ownTicks.contains(pending.id)
        }
        // Bestätigte Haken braucht es nicht mehr, sobald der Stand sie zeigt
        // oder die Fälligkeit weiter ist.
        confirmedChores = confirmedChores.filter { task, due in
            guard let item = items.first(where: { $0.id == task }) else { return false }
            return item.nextDue == due && !item.isDone
        }
        // Bei Bedarf: eigene Haken nur für heute, solange die Aufgabe noch da
        // ist und der Stand sie noch nicht kennt (ein älteres iPhone kennt sie
        // nie einzeln: dann bis morgen).
        var kept: [UUID: [WatchChoreTick]] = [:]
        for (task, ticks) in confirmedTicks {
            guard let item = items.first(where: { $0.id == task && $0.isOnDemand }) else { continue }
            let left = ticks.filter { tick in
                PlainDay.string(from: tick.at) == today && !(item.todayTicks ?? []).contains { $0.id == tick.id }
            }
            if !left.isEmpty { kept[task] = left }
        }
        confirmedTicks = kept
        // Zurückgenommen: merken, bis der Stand den Haken nicht mehr zeigt.
        let shownTicks = Set(items.flatMap { $0.todayTicks ?? [] }.map(\.id))
        undoneTicks = undoneTicks.intersection(shownTicks)
    }
}

// MARK: - Großer Knopf im Detail (Uhr)

/// Was der große Knopf im Detail einer Aufgabe mit Punkten auf der Uhr zeigt.
/// Gesperrt, wo der Kreis in der Zeile nur einen Hinweis gäbe; der Grund steht darunter.
nonisolated enum WatchChoreDetailButton: Equatable, Sendable {
    case complete
    case waiting
    case locked(from: String)
    case done
    case undo
    case undoWaiting
    case notOwn
    case tooOld

    /// Eine Aufgabe; `inDoneToday`: geöffnet aus „Erledigt heute“ (Bei Bedarf).
    static func forChore(
        isPending: Bool, availableFrom: String?, isDone: Bool, isDoneToday: Bool,
        isOnDemand: Bool, inDoneToday: Bool
    ) -> Self {
        if isPending { return .waiting }
        if isOnDemand { return inDoneToday ? .done : .complete }
        if let availableFrom { return .locked(from: availableFrom) }
        if isDone || isDoneToday { return .done }
        return .complete
    }

    /// Ein Haken unter „Erledigt heute“: nur der eigene, in den ersten 48 Stunden.
    static func forTick(_ tick: WatchChoreTick, isUndoing: Bool) -> Self {
        if isUndoing { return .undoWaiting }
        if tick.canUndo { return .undo }
        return tick.name == "Du" ? .tooOld : .notOwn
    }

    var title: String {
        switch self {
        case .complete: "Abhaken"
        case .waiting, .undoWaiting: "Wartet aufs iPhone"
        case .locked(let from): "Geht erst \(from)"
        case .done: "Schon erledigt"
        case .undo, .notOwn, .tooOld: "Zurücknehmen"
        }
    }

    var isEnabled: Bool { self == .complete || self == .undo }

    /// Zurücknehmen statt Abhaken (Symbol und Farbe des Knopfs).
    var isUndo: Bool {
        switch self {
        case .undo, .undoWaiting, .notOwn, .tooOld: true
        default: false
        }
    }

    /// Erklärung unter einem gesperrten Knopf.
    var reason: String? {
        switch self {
        case .notOwn: "Zurücknehmen kann nur, wer abgehakt hat."
        case .tooOld: "Zurücknehmen geht nur in den ersten 48 Stunden."
        default: nil
        }
    }
}
