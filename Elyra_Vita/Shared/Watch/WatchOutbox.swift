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

    /// Noch nie gesendet oder zu lange ohne Antwort.
    static func isDue(_ entry: some WatchPending, now: Date) -> Bool {
        guard let sentAt = entry.sentAt else { return true }
        return now.timeIntervalSince(sentAt) >= resendAfter
    }

    /// Übergibt alles Fällige in der Reihenfolge der Schlange an `deliver` und
    /// merkt sich den Zeitpunkt. Was sich nicht kodieren lässt, bleibt unverändert.
    /// `isDue` ersetzt die übliche Wiederholungsregel.
    static func send<Entry: WatchPending>(
        _ queue: inout [Entry],
        now: Date,
        isDue: ((Entry) -> Bool)? = nil,
        userInfo: (Entry) throws -> [String: Any],
        deliver: ([String: Any]) -> Void
    ) {
        for index in queue.indices {
            let entry = queue[index]
            guard isDue?(entry) ?? Self.isDue(entry, now: now),
                  let info = try? userInfo(entry) else { continue }
            deliver(info)
            queue[index].sentAt = now
        }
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
