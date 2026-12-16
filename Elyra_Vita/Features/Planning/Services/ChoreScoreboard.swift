import Foundation

// MARK: - ChoreScoreboard

/// Monatswertung der Haushaltspunkte, rein gerechnet aus den Erledigungen, die
/// schon auf dem Gerät liegen. Zurückgenommene Haken sind dort bereits entfernt;
/// ausgelassene Runden zählen weder als Erledigung noch mit Punkten.
/// Der Monat ergibt sich aus dem Tag des Abhakens (`doneOn`, Gerätekalender).
nonisolated enum ChoreScoreboard {
    /// Eine Zeile der Rangliste. `userID` nil steht für alle, deren Konto
    /// gelöscht ist; sie erscheinen gebündelt als „Ehemaliges Mitglied“.
    struct Standing: Equatable, Identifiable {
        let userID: UUID?
        let points: Int
        /// Anzahl der Erledigungen im Monat.
        let count: Int
        /// Platz in der Rangliste; gleiche Punkte teilen sich den Platz.
        let rank: Int
        let isWinner: Bool

        var id: String { userID.map(\.uuidString) ?? "former" }
    }

    struct Month: Equatable, Identifiable {
        /// „2026-12“.
        let key: String
        let standings: [Standing]

        var id: String { key }
        var winners: [Standing] { standings.filter(\.isWinner) }
        /// Es wurde etwas erledigt.
        var hasActivity: Bool { standings.contains { $0.count > 0 } }
        var totalPoints: Int { standings.reduce(0) { $0 + $1.points } }
    }

    /// „2026-12“ aus „2026-12-16“; nil bei ungültigem Tag.
    static func monthKey(ofDay day: String) -> String? {
        guard PlainDay.isValid(day) else { return nil }
        return String(day.prefix(7))
    }

    static func monthKey(for date: Date, calendar: Calendar = .current) -> String {
        String(PlainDay.string(from: date, calendar: calendar).prefix(7))
    }

    /// Wertung eines Monats. Alle `members` stehen darin, auch mit 0 Punkten.
    /// Wer erledigt hat, aber nicht (mehr) in `members` steht, kommt dazu.
    /// Sortiert nach Punkten, bei gleichen Punkten in der Reihenfolge von
    /// `members`; „Ehemaliges Mitglied“ steht bei gleichen Punkten hinten.
    /// Sieger sind alle mit den meisten Punkten (mindestens 1); „Ehemaliges
    /// Mitglied“ kann nie gewinnen.
    static func month(_ key: String, completions: [TaskCompletion], members: [UUID]) -> Month {
        var points: [UUID?: Int] = [:]
        var counts: [UUID?: Int] = [:]
        for completion in completions where !completion.isSkipped && monthKey(ofDay: completion.doneOn) == key {
            points[completion.userID, default: 0] += completion.points
            counts[completion.userID, default: 0] += 1
        }

        var order: [UUID?] = []
        for member in members where !order.contains(where: { $0 == member }) { order.append(member) }
        let extras = points.keys.compactMap { $0 }.filter { id in !members.contains(id) }.sorted { $0.uuidString < $1.uuidString }
        order += extras.map { Optional($0) }
        if points[nil] != nil { order.append(nil) }

        let ranked = order.enumerated()
            .map { (index: $0.offset, user: $0.element, points: points[$0.element] ?? 0) }
            .sorted { $0.points != $1.points ? $0.points > $1.points : $0.index < $1.index }
        let best = ranked.filter { $0.user != nil }.map(\.points).max() ?? 0

        var standings: [Standing] = []
        for (position, entry) in ranked.enumerated() {
            let rank = position > 0 && ranked[position - 1].points == entry.points
                ? standings[position - 1].rank : position + 1
            standings.append(Standing(
                userID: entry.user, points: entry.points, count: counts[entry.user] ?? 0, rank: rank,
                isWinner: entry.user != nil && best > 0 && entry.points == best
            ))
        }
        return Month(key: key, standings: standings)
    }

    /// Monate mit mindestens einer Erledigung, neueste zuerst.
    static func monthKeys(of completions: [TaskCompletion]) -> [String] {
        Array(Set(completions.filter { !$0.isSkipped }.compactMap { monthKey(ofDay: $0.doneOn) })).sorted(by: >)
    }

    /// Der laufende Monat (auch ohne Erledigungen) und danach frühere Monate mit Erledigungen.
    static func months(completions: [TaskCompletion], members: [UUID], now: Date = .now, calendar: Calendar = .current) -> [Month] {
        let current = monthKey(for: now, calendar: calendar)
        let earlier = monthKeys(of: completions).filter { $0 < current }
        return ([current] + earlier).map { month($0, completions: completions, members: members) }
    }
}
