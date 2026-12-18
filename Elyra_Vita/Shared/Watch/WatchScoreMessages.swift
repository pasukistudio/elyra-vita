import Foundation

// MARK: - Haushaltspunkte auf der Uhr

/// Eine Person in der Monatswertung, fertig benannt („Du“, „Anna“). Die Uhr
/// bekommt keine Konto-IDs.
nonisolated struct WatchScoreRow: Codable, Equatable, Sendable {
    var name: String
    var points: Int
    /// Platz; gleiche Punkte teilen sich den Platz.
    var rank: Int
    var isMe: Bool
    /// Vorn mit mindestens einem Punkt (bei Gleichstand mehrere).
    var isLeader: Bool
}

/// Wertung einer Liste mit Punkten für einen Monat.
nonisolated struct WatchScoreBoard: Codable, Equatable, Identifiable, Sendable {
    var listID: UUID
    var listName: String
    /// „2026-12“.
    var month: String
    /// „Du führst“, „Gleichstand: …“, „Noch keine Punkte“ (wie auf dem iPhone).
    var headline: String
    var standings: [WatchScoreRow]

    var id: UUID { listID }
}

/// Stand für die Uhr. `boards` ist leer ohne Konto, Haushalt oder Liste mit
/// Punkten; die zuletzt benutzte Liste steht vorn.
nonisolated struct WatchScoreState: Codable, Equatable, Sendable {
    var boards: [WatchScoreBoard]
    var builtAt: Date
}

/// Eigener Schlüssel im Application Context: Ältere Uhr-Apps lesen ihn nicht.
nonisolated enum WatchScoreMessage {
    static let stateKey = "scoreState"

    static func context(for state: WatchScoreState) throws -> [String: Any] {
        [stateKey: try coding.encode(state)]
    }

    static func state(from context: [String: Any]) -> WatchScoreState? {
        coding.decode(WatchScoreState.self, key: stateKey, from: context)
    }

    private static let coding = WatchCoding.plain
}

// MARK: - Anzeige

/// Texte für Karte und Wertungsansicht der Uhr. Rein gerechnet, damit es sich
/// ohne Uhr testen lässt.
nonisolated enum WatchScoreFormat {
    /// So alt darf ein Stand sein, bevor „Stand: …“ dabeisteht.
    static let staleAfter: TimeInterval = 12 * 3600

    enum Status: Equatable {
        /// Noch nie ein Stand vom iPhone.
        case notLoaded
        /// Stand vom iPhone, aber ohne Liste mit Punkten: keine Karte.
        case empty
        /// Die Daten gehören zu einem früheren Monat.
        case newMonth(WatchScoreBoard)
        case current(WatchScoreBoard)
    }

    static func monthKey(for date: Date, calendar: Calendar = .current) -> String {
        String(PlainDay.string(from: date, calendar: calendar).prefix(7))
    }

    static func status(_ state: WatchScoreState?, now: Date = .now, calendar: Calendar = .current) -> Status {
        guard let state else { return .notLoaded }
        guard let board = state.boards.first else { return .empty }
        return board.month == monthKey(for: now, calendar: calendar) ? .current(board) : .newMonth(board)
    }

    /// Älter als 12 Stunden.
    static func isStale(_ state: WatchScoreState, now: Date = .now) -> Bool {
        now.timeIntervalSince(state.builtAt) > staleAfter
    }

    /// Titel der Karte: Listenname, sonst „Punkte“.
    static func title(_ board: WatchScoreBoard?) -> String {
        let name = board?.listName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "Punkte" : name
    }

    static func me(_ board: WatchScoreBoard) -> WatchScoreRow? {
        board.standings.first(where: \.isMe)
    }

    /// „42 : 38“ bei zwei Personen (meine zuerst), sonst „Platz 1 · 42“.
    static func value(_ board: WatchScoreBoard) -> String {
        let rows = board.standings
        if rows.count == 2, let mine = rows.first(where: \.isMe), let other = rows.first(where: { !$0.isMe }) {
            return "\(mine.points) : \(other.points)"
        }
        if let mine = me(board) { return "Platz \(mine.rank) · \(mine.points)" }
        return rows.first.map { "\($0.name) · \($0.points)" } ?? "–"
    }

    /// Bei großer Schrift zwei Zeilen: „Platz 1“ / „42 Punkte“.
    static func valueLines(_ board: WatchScoreBoard) -> [String] {
        guard let mine = me(board) else { return [] }
        return ["Platz \(mine.rank)", points(mine.points)]
    }

    static func points(_ points: Int) -> String {
        points == 1 ? "1 Punkt" : "\(points) Punkte"
    }

    /// VoiceOver für die ganze Karte.
    static func spokenCard(_ status: Status) -> String {
        switch status {
        case .notLoaded: return "Haushaltspunkte, noch nicht geladen"
        case .empty: return "Haushaltspunkte, keine Liste mit Punkten"
        case .newMonth: return "Haushaltspunkte, neuer Monat, noch kein Stand"
        case .current(let board):
            var parts = ["Haushaltspunkte"]
            if let mine = me(board) {
                parts.append("Platz \(mine.rank) von \(board.standings.count)")
            }
            parts += board.standings.map { "\(spokenName($0)) \(points($0.points))" }
            if board.headline.hasPrefix("Gleichstand") { parts.append("Gleichstand") }
            return parts.joined(separator: ", ")
        }
    }

    /// Eine Zeile der Wertung: „Platz 1, Anna, 38 Punkte, vorn“.
    static func spokenRow(_ row: WatchScoreRow) -> String {
        let text = "Platz \(row.rank), \(spokenName(row)), \(points(row.points))"
        return row.isLeader ? "\(text), vorn" : text
    }

    /// „Du“ wird klein gesprochen mitten im Satz („du 42 Punkte“).
    private static func spokenName(_ row: WatchScoreRow) -> String {
        row.isMe ? "du" : row.name
    }
}
