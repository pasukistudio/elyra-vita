import Foundation

// MARK: - Warteschlangen der Uhr

/// Ein Eintrag, der ans iPhone muss. `sentAt` ist der Zeitpunkt der letzten Übergabe.
nonisolated protocol WatchPending {
    var sentAt: Date? { get set }
}

extension PendingHabit: WatchPending {}

/// Gemeinsame Regeln der Sende-Warteschlangen. Ohne WatchConnectivity, damit sie
/// sich auf dem iPhone testen lassen.
nonisolated enum WatchOutbox {
    /// Nach so vielen Sekunden ohne Antwort geht ein Eintrag noch einmal raus
    /// (das iPhone erkennt die ID).
    static let resendAfter: TimeInterval = 300
    /// Ist das iPhone erreichbar, geht ein Eintrag ohne Antwort schon nach so
    /// vielen Sekunden noch einmal raus: als Nachricht, die die App weckt.
    static let reachableResendAfter: TimeInterval = 30

    /// Noch nie gesendet oder zu lange ohne Antwort. `reachable`: Das iPhone
    /// ist gerade erreichbar, dann gilt die kürzere Frist.
    static func isDue(_ entry: some WatchPending, now: Date, reachable: Bool = false) -> Bool {
        guard let sentAt = entry.sentAt else { return true }
        return now.timeIntervalSince(sentAt) >= (reachable ? reachableResendAfter : resendAfter)
    }

    /// Dieselbe Übertragung liegt noch beim System: Eine zweite käme später
    /// nur doppelt an (bei Punkten jedes Mal eine Anfrage an den Server).
    /// Verglichen wird der Inhalt: Der JSONEncoder ordnet die Schlüssel nicht fest.
    static func isOutstanding(_ info: [String: Any], in outstanding: [[String: Any]]) -> Bool {
        let wanted = normalized(info)
        return outstanding.contains { normalized($0).isEqual(wanted) }
    }

    private static func normalized(_ info: [String: Any]) -> NSDictionary {
        NSDictionary(dictionary: info.mapValues { value -> Any in
            if let data = value as? Data, let object = try? JSONSerialization.jsonObject(with: data) { return object }
            return value
        })
    }

    /// Übergibt alles Fällige in der Reihenfolge der Schlange an `deliver` und
    /// merkt sich den Zeitpunkt. Was sich nicht kodieren lässt, bleibt unverändert.
    /// `isDue` ersetzt die übliche Wiederholungsregel; `reachable` verkürzt sie.
    static func send<Entry: WatchPending>(
        _ queue: inout [Entry],
        now: Date,
        reachable: Bool = false,
        isDue: ((Entry) -> Bool)? = nil,
        userInfo: (Entry) throws -> [String: Any],
        deliver: ([String: Any]) -> Void
    ) {
        for index in queue.indices {
            let entry = queue[index]
            guard isDue?(entry) ?? Self.isDue(entry, now: now, reachable: reachable),
                  let info = try? userInfo(entry) else { continue }
            deliver(info)
            queue[index].sentAt = now
        }
    }
}

/// Wann die Uhr das iPhone nach dem neuesten Stand fragt. Jede Anfrage weckt
/// die App dort und löst einen Abgleich aus, deshalb gedrosselt.
nonisolated struct WatchStateRequestThrottle: Equatable {
    /// Mindestabstand zweier Anfragen, etwa bei mehrmaligem Öffnen kurz hintereinander.
    static let minimumInterval: TimeInterval = 30
    /// Abstand der Wiederholung, solange eine Liste offen ist.
    static let repeatInterval: TimeInterval = 60
    /// Abstände, solange nur der Stand veraltet ist und das iPhone keinen
    /// neuen schickt; der letzte gilt weiter.
    static let staleIntervals: [TimeInterval] = [60, 120, 300]
    /// Abstände nach Anfragen, die nicht ankamen; der letzte gilt weiter.
    static let failureIntervals: [TimeInterval] = [minimumInterval, 60, 120, 300]

    private(set) var lastSentAt: Date?
    /// Die App wurde geöffnet, die Anfrage ist aber noch nicht raus (iPhone
    /// nicht erreichbar oder die letzte Anfrage ist zu frisch).
    private(set) var isPending = false
    /// Wiederholungen seit dem Öffnen, während der Stand veraltet blieb.
    private var staleRepeats = 0
    /// Gescheiterte Anfragen seit dem Öffnen oder dem letzten Stand.
    private var failures = 0
    /// Die nächste Anfrage ist die erste nach dem Öffnen: Nur sie lässt das
    /// iPhone auch Apple Health auswerten.
    private(set) var isFirstSinceOpening = false

    /// Die Uhr-App ist vorne: so bald wie möglich fragen.
    mutating func appBecameActive() {
        isPending = true
        isFirstSinceOpening = true
        staleRepeats = 0
        failures = 0
    }

    /// Die Uhr-App ist im Hintergrund: Niemand wartet mehr auf die Antwort.
    mutating func appLeftForeground() { isPending = false }

    /// Die Anfrage kam nicht an: nach dem Mindestabstand noch einmal, bei
    /// weiteren Fehlern seltener. `wasFirst`: Es war die erste nach dem Öffnen.
    mutating func sendingFailed(wasFirst: Bool = false) {
        isPending = true
        failures += 1
        if wasFirst { isFirstSinceOpening = true }
    }

    /// Ein neuer Stand ist da: Das iPhone antwortet wieder.
    mutating func stateReceived() { failures = 0 }

    /// Ob jetzt gefragt wird; merkt sich dann den Zeitpunkt. Ohne erneutes
    /// Öffnen wird bei offener Liste (`isListOpen`) jede Minute gefragt, bei
    /// veraltetem Stand (`isStale`) in wachsenden Abständen.
    mutating func takeRequest(now: Date, reachable: Bool, isListOpen: Bool, isStale: Bool) -> Bool {
        if !isStale { staleRepeats = 0 }
        guard reachable, let interval = interval(isListOpen: isListOpen, isStale: isStale) else { return false }
        // Eine zurückgestellte Uhrzeit soll das Fragen nicht blockieren.
        if let lastSentAt, lastSentAt <= now, now.timeIntervalSince(lastSentAt) < interval { return false }
        lastSentAt = now
        isPending = false
        isFirstSinceOpening = false
        if isStale { staleRepeats += 1 }
        return true
    }

    /// Der kürzeste Abstand, der gerade gilt; `nil`, wenn nichts zu fragen ist.
    private func interval(isListOpen: Bool, isStale: Bool) -> TimeInterval? {
        var intervals: [TimeInterval] = []
        if isPending { intervals.append(Self.step(failures, of: Self.failureIntervals)) }
        if isListOpen { intervals.append(Self.repeatInterval) }
        // Nach einem Fehler gilt die Pause dafür, nicht die kürzere hier.
        if isStale, !isPending { intervals.append(Self.step(staleRepeats, of: Self.staleIntervals)) }
        return intervals.min()
    }

    /// Der Abstand nach `count` Versuchen: nach dem ersten der erste.
    private static func step(_ count: Int, of intervals: [TimeInterval]) -> TimeInterval {
        intervals[min(max(count - 1, 0), intervals.count - 1)]
    }
}

/// Stände und Warteschlangen der Uhr in den `UserDefaults`, als JSON.
nonisolated enum WatchDefaults {
    static func load<Value: Decodable>(
        _ type: Value.Type,
        key: String,
        from defaults: UserDefaults = .standard
    ) -> Value? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func save(_ value: some Encodable, key: String, to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }
}
