import Foundation

// MARK: - Gewohnheiten auf der Uhr

/// Eine Gewohnheit, die heute fällig ist, so wie die Uhr sie zeigt.
nonisolated struct WatchHabitItem: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var isDone: Bool
    /// Uhrzeit der Erinnerung (z. B. "08:00"); fehlt ohne Erinnerung und bei älteren Ständen.
    var time: String? = nil
    /// SF-Symbol wie auf dem iPhone; fehlt bei älteren Ständen.
    var symbolName: String? = nil
    /// Rohwert aus `HabitColor`; fehlt ohne eigene Farbe (dann Grün) und bei älteren Ständen.
    var colorName: String? = nil
    /// Uhrzeit der Erinnerung in Minuten ab Mitternacht; fehlt ohne Erinnerung
    /// und bei älteren Ständen (dann aus `time` gelesen, soweit möglich).
    var minutes: Int? = nil

    /// Minuten ab Mitternacht für Sortierung und Widgets; `nil` ohne Uhrzeit.
    var clockMinutes: Int? {
        minutes ?? time.flatMap(HabitAgenda.minutes(fromClockText:))
    }
}

/// Die heute fälligen Gewohnheiten vom iPhone.
nonisolated struct WatchHabitState: Codable, Equatable, Sendable {
    /// Tag, zu dem die Liste gehört (Beginn des Tages).
    var day: Date
    var items: [WatchHabitItem]
    /// Plan für den folgenden Tag (noch nichts erledigt, Uhrzeiten seines
    /// Wochentags). Damit zeigen Uhr und Widgets nach Mitternacht die richtige
    /// Liste, bevor das iPhone einen neuen Stand schickt. Fehlt bei älteren Ständen.
    var nextDay: Date? = nil
    var nextItems: [WatchHabitItem]? = nil

    /// Der Plan des folgenden Tages als eigener Stand.
    var nextState: WatchHabitState? {
        guard let nextDay, let nextItems else { return nil }
        return WatchHabitState(day: nextDay, items: nextItems)
    }

    /// Die Liste für `date`: dieser Stand, am Folgetag sein Plan, sonst `nil`.
    func resolved(on date: Date, calendar: Calendar = .current) -> WatchHabitState? {
        if calendar.isDate(day, inSameDayAs: date) { return self }
        if let next = nextState, calendar.isDate(next.day, inSameDayAs: date) { return next }
        return nil
    }
}

/// Abhaken oder Zurücknehmen auf der Uhr. Das Ergebnis ist ein Zustand und
/// kein Zähler: dieselbe Nachricht zweimal zu verarbeiten ändert nichts.
nonisolated struct WatchHabitRequest: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var habitID: UUID
    var day: Date
    var isDone: Bool

    init(id: UUID = UUID(), habitID: UUID, day: Date, isDone: Bool) {
        self.id = id
        self.habitID = habitID
        self.day = day
        self.isDone = isDone
    }
}

/// Eine Änderung, die das iPhone noch nicht bestätigt hat.
nonisolated struct PendingHabit: Codable, Equatable, Identifiable, Sendable {
    var request: WatchHabitRequest
    /// Wann sie zuletzt an das iPhone gegeben wurde.
    var sentAt: Date?

    var id: UUID { request.id }
}

/// Regeln der Warteschlange auf der Uhr. Jede Änderung gilt nur für ihren Tag:
/// Eine liegengebliebene wird nicht als heute angezeigt, bleibt aber erhalten,
/// bis sie zugestellt ist, damit das iPhone sie für ihren Tag bucht.
nonisolated enum WatchHabitQueue {
    static let resendAfter = WatchOutbox.resendAfter

    /// Der Stand mit den eigenen, noch offenen Änderungen desselben Tages darüber.
    static func merged(
        _ state: WatchHabitState,
        with queue: [PendingHabit],
        calendar: Calendar = .current
    ) -> [WatchHabitItem] {
        state.items.map { item in
            var shown = item
            if let pending = queue.last(where: {
                $0.request.habitID == item.id && calendar.isDate($0.request.day, inSameDayAs: state.day)
            }) {
                shown.isDone = pending.request.isDone
            }
            return shown
        }
    }

    /// Eine neue Änderung ersetzt nur die derselben Gewohnheit am selben Tag.
    static func adding(
        _ request: WatchHabitRequest,
        to queue: [PendingHabit],
        calendar: Calendar = .current
    ) -> [PendingHabit] {
        queue.filter { !isSameEntry($0.request, request, calendar: calendar) }
            + [PendingHabit(request: request, sentAt: nil)]
    }

    /// Was ein Stand desselben Tages schon zeigt oder nicht mehr kennt, ist
    /// bestätigt. Über andere Tage sagt er nichts.
    static func removingConfirmed(
        by state: WatchHabitState,
        from queue: [PendingHabit],
        calendar: Calendar = .current
    ) -> [PendingHabit] {
        queue.filter { pending in
            guard calendar.isDate(pending.request.day, inSameDayAs: state.day) else { return true }
            guard let item = state.items.first(where: { $0.id == pending.request.habitID }) else { return false }
            return item.isDone != pending.request.isDone
        }
    }

    /// Noch nie gesendet, oder von heute und zu lange ohne Bestätigung. Für
    /// vergangene Tage kommt kein Stand mehr; dort genügt die Übergabe an das System.
    static func isDue(_ pending: PendingHabit, now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard let sentAt = pending.sentAt else { return true }
        return !isPast(pending.request, now: now, calendar: calendar)
            && now.timeIntervalSince(sentAt) >= resendAfter
    }

    /// Entfernt übergebene Änderungen vergangener Tage, die das System nicht
    /// mehr vorhält: Sie sind beim iPhone.
    static func removingDelivered(
        from queue: [PendingHabit],
        outstanding: Set<UUID>,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [PendingHabit] {
        queue.filter { pending in
            pending.sentAt == nil
                || !isPast(pending.request, now: now, calendar: calendar)
                || outstanding.contains(pending.id)
        }
    }

    /// Die Zustellung ist gescheitert: noch einmal senden. Eine neuere Änderung
    /// desselben Tages geht vor.
    static func requeueing(
        _ request: WatchHabitRequest,
        in queue: [PendingHabit],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [PendingHabit] {
        if let index = queue.firstIndex(where: { $0.id == request.id }) {
            var result = queue
            result[index].sentAt = nil
            return result
        }
        // Für heute Fehlendes hat ein Stand schon bestätigt.
        guard isPast(request, now: now, calendar: calendar),
              !queue.contains(where: { isSameEntry($0.request, request, calendar: calendar) })
        else { return queue }
        return queue + [PendingHabit(request: request, sentAt: nil)]
    }

    private static func isSameEntry(_ first: WatchHabitRequest, _ second: WatchHabitRequest, calendar: Calendar) -> Bool {
        first.habitID == second.habitID && calendar.isDate(first.day, inSameDayAs: second.day)
    }

    private static func isPast(_ request: WatchHabitRequest, now: Date, calendar: Calendar) -> Bool {
        calendar.compare(request.day, to: now, toGranularity: .day) == .orderedAscending
    }
}

nonisolated enum WatchHabitMessage {
    /// Schlüssel im User Info (Uhr zum iPhone).
    static let requestKey = "habitToggle"
    /// Die Uhr bittet das iPhone um den neuesten Stand (beim Öffnen, bei offener
    /// Liste und nach Mitternacht). Es sendet seinen Stand und gleicht dann mit
    /// dem Server ab. Ältere iPhone-Versionen übergehen die Nachricht.
    static let stateRequestKey = "stateRequest"
    /// Zusatz zu `stateRequestKey`: eine Wiederholung bei weiter offener App.
    /// Das iPhone wertet dafür Apple Health nicht noch einmal aus. Ältere
    /// Versionen der Uhr schicken ihn nicht, ältere des iPhones übergehen ihn.
    static let stateRequestRepeatKey = "stateRequestRepeat"

    static func stateRequest(isRepeat: Bool) -> [String: Any] {
        isRepeat ? [stateRequestKey: true, stateRequestRepeatKey: true] : [stateRequestKey: true]
    }

    /// Ob die Nachricht um den Stand bittet und ob sie eine Wiederholung ist.
    static func stateRequestIsRepeat(_ message: [String: Any]) -> Bool? {
        guard message[stateRequestKey] != nil else { return nil }
        return message[stateRequestRepeatKey] as? Bool ?? false
    }
    /// Schlüssel im Application Context (iPhone zur Uhr).
    static let stateKey = "habitState"

    static func userInfo(for request: WatchHabitRequest) throws -> [String: Any] {
        [requestKey: try coding.encode(request)]
    }

    static func context(for state: WatchHabitState) throws -> [String: Any] {
        [stateKey: try coding.encode(state)]
    }

    static func request(from userInfo: [String: Any]) -> WatchHabitRequest? {
        coding.decode(WatchHabitRequest.self, key: requestKey, from: userInfo)
    }

    static func state(from context: [String: Any]) -> WatchHabitState? {
        coding.decode(WatchHabitState.self, key: stateKey, from: context)
    }

    /// Datumsformat dieser Nachrichten; nicht ändern (siehe `WatchCoding`).
    private static let coding = WatchCoding.iso8601
}
