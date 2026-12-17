import Foundation
import Observation
import OSLog
import Supabase

// MARK: - Regeln

/// Preis für die Monatswertung: ein freiwilliger Text je Liste und Monat.
/// Der Server erlaubt Änderungen nur im laufenden und im kommenden Monat.
nonisolated enum ChorePrizeRules {
    static let maxLength = 80

    /// Zeilenumbrüche und doppelte Leerzeichen werden zu einem Leerzeichen.
    static func normalized(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
    }

    static func isTooLong(_ text: String) -> Bool {
        normalized(text).count > maxLength
    }

    /// Der laufende und der kommende Monat auf dem Gerät, zum Beispiel ["2026-12", "2027-01"].
    static func editableMonths(now: Date = .now, calendar: Calendar = .current) -> [String] {
        let current = ChoreScoreboard.monthKey(for: now, calendar: calendar)
        let start = calendar.dateInterval(of: .month, for: now)?.start ?? now
        let next = calendar.date(byAdding: .month, value: 1, to: start)
            .map { ChoreScoreboard.monthKey(for: $0, calendar: calendar) }
        return [current] + (next.map { [$0] } ?? [])
    }

    static func isEditable(_ monthKey: String, now: Date = .now, calendar: Calendar = .current) -> Bool {
        editableMonths(now: now, calendar: calendar).contains(monthKey)
    }

    /// „2026-12“ → „2026-12-01“ für den Server.
    static func serverMonth(_ monthKey: String) -> String {
        monthKey + "-01"
    }

    /// „2026-12-01“ → „2026-12“.
    static func monthKey(fromServer value: String) -> String? {
        ChoreScoreboard.monthKey(ofDay: String(value.prefix(10)))
    }

    static func cacheKey(list: UUID, month: String) -> String {
        "\(SyncFormat.key(list))/\(month)"
    }

    /// Der Server kennt die Tabelle oder Funktion noch nicht (Migration fehlt).
    static func isMissingOnServer(_ message: String) -> Bool {
        let names = ["household_prizes", "set_household_prize"]
        guard names.contains(where: message.contains) else {
            return message.contains("PGRST205") || message.contains("PGRST202")
        }
        return message.contains("Could not find") || message.contains("does not exist")
            || message.contains("PGRST205") || message.contains("PGRST202")
    }

    static func message(forServerMessage message: String) -> String {
        let known: [(String, String)] = [
            ("month closed", "Dieser Monat ist vorbei. Sein Preis bleibt, wie er ist."),
            ("month too far ahead", "Einen Preis kannst du nur für diesen und den nächsten Monat festlegen."),
            ("prize too long", "Der Preis darf höchstens \(maxLength) Zeichen lang sein."),
            ("list does not count points", "Diese Liste zählt keine Punkte."),
            ("list not found", "Die Liste gehört nicht mehr zu deinem Haushalt."),
            ("account required", "Dafür brauchst du ein Konto."),
            ("permission denied", "Dafür brauchst du ein Konto im Haushalt."),
            ("missing argument", "Das hat nicht geklappt. Versuch es bitte noch einmal."),
        ]
        if let match = known.first(where: { message.contains($0.0) }) { return match.1 }
        if isMissingOnServer(message) { return "Preise kennt der Server noch nicht." }
        if message.localizedCaseInsensitiveContains("offline") || message.localizedCaseInsensitiveContains("network") {
            return offline
        }
        return "Das hat nicht geklappt: \(message)"
    }

    static let offline = "Keine Verbindung. Den Preis kannst du nur mit Internet ändern."
}

// MARK: - Server

nonisolated struct ChorePrizeRow: Codable, Equatable, Sendable {
    let list_id: UUID
    /// „2026-12-01“.
    let month: String
    let prize: String
}

protocol ChorePrizeBackend {
    func fetch(list: UUID) async throws -> [ChorePrizeRow]
    /// `month` als „2026-12-01“; ein leerer Text entfernt den Preis.
    func set(list: UUID, month: String, prize: String) async throws
}

struct SupabaseChorePrizeBackend: ChorePrizeBackend {
    func fetch(list: UUID) async throws -> [ChorePrizeRow] {
        try await BackendClient.shared.from("household_prizes")
            .select("list_id,month,prize")
            .eq("list_id", value: SyncFormat.key(list))
            .execute().value
    }

    func set(list: UUID, month: String, prize: String) async throws {
        try await BackendClient.shared.rpc("set_household_prize", params: [
            "list": SyncFormat.key(list),
            "target_month": month,
            "prize": prize,
        ]).execute()
    }
}

// MARK: - ChorePrizes

/// Preise der Monatswertung. Die App liest und schreibt die Tabelle direkt,
/// ohne den Abgleich. Ein kleiner Zwischenspeicher zeigt den letzten Stand
/// auch ohne Netz; Abmelden und Austreten leeren ihn. Solange der Server die
/// Tabelle nicht kennt, bleibt die Funktion verborgen.
@MainActor
@Observable
final class ChorePrizes {
    static let shared = ChorePrizes()

    /// Der Server kennt Preise (letzte Antwort).
    private(set) var isAvailable: Bool
    private(set) var prizes: [String: String]
    private(set) var isSaving = false

    @ObservationIgnored private let backend: ChorePrizeBackend
    /// Ohne angemeldetes Konto geht keine Anfrage an den Server.
    @ObservationIgnored private let isSignedIn: () -> Bool
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let logger = Logger.vita("Prizes")
    #if DEBUG
    @ObservationIgnored private var isDemo = false
    #endif

    static let prizesKey = "householdPrizes.prizes"
    static let availableKey = "householdPrizes.available"

    init(
        backend: ChorePrizeBackend = SupabaseChorePrizeBackend(),
        isSignedIn: @escaping () -> Bool = { BackendClient.isConfigured && BackendClient.isSignedIn },
        defaults: UserDefaults = .standard
    ) {
        self.backend = backend
        self.isSignedIn = isSignedIn
        self.defaults = defaults
        prizes = defaults.dictionary(forKey: Self.prizesKey) as? [String: String] ?? [:]
        isAvailable = defaults.bool(forKey: Self.availableKey)
    }

    func prize(list: UUID, month: String) -> String? {
        prizes[ChorePrizeRules.cacheKey(list: list, month: month)]
    }

    /// Lädt die Preise einer Liste. Ohne Netz bleibt der gespeicherte Stand.
    func refresh(list: UUID) async {
        #if DEBUG
        if isDemo { return }
        #endif
        guard isSignedIn() else { return }
        do {
            let rows = try await backend.fetch(list: list)
            let prefix = SyncFormat.key(list) + "/"
            var updated = prizes.filter { !$0.key.hasPrefix(prefix) }
            for row in rows where row.list_id == list {
                guard let month = ChorePrizeRules.monthKey(fromServer: row.month) else { continue }
                updated[ChorePrizeRules.cacheKey(list: list, month: month)] = row.prize
            }
            prizes = updated
            isAvailable = true
            persist()
        } catch {
            if ChorePrizeRules.isMissingOnServer(Self.text(of: error)) {
                clear()
            } else {
                logger.error("Preise laden fehlgeschlagen: \(error.localizedDescription)")
            }
        }
    }

    /// Setzt oder leert den Preis. Gibt bei einem Fehler die Meldung zurück.
    func save(_ text: String, list: UUID, month: String, now: Date = .now, calendar: Calendar = .current) async -> String? {
        guard isSignedIn() else {
            return "Dafür brauchst du ein Konto im Haushalt. Melde dich unter Profil › Haushalt und Konto an."
        }
        guard ChorePrizeRules.isEditable(month, now: now, calendar: calendar) else {
            return ChorePrizeRules.message(forServerMessage: "month closed")
        }
        let value = ChorePrizeRules.normalized(text)
        guard value.count <= ChorePrizeRules.maxLength else {
            return ChorePrizeRules.message(forServerMessage: "prize too long")
        }
        guard !isSaving else { return nil }
        isSaving = true
        defer { isSaving = false }
        do {
            try await backend.set(list: list, month: ChorePrizeRules.serverMonth(month), prize: value)
            prizes[ChorePrizeRules.cacheKey(list: list, month: month)] = value.isEmpty ? nil : value
            persist()
            return nil
        } catch {
            logger.error("Preis speichern fehlgeschlagen: \(error.localizedDescription)")
            if error is URLError { return ChorePrizeRules.offline }
            let message = Self.text(of: error)
            if ChorePrizeRules.isMissingOnServer(message) { clear() }
            return ChorePrizeRules.message(forServerMessage: message)
        }
    }

    /// Beim Abmelden, Löschen des Kontos und Verlassen eines Haushalts.
    func clear() {
        prizes = [:]
        isAvailable = false
        #if DEBUG
        isDemo = false
        #endif
        defaults.removeObject(forKey: Self.prizesKey)
        defaults.removeObject(forKey: Self.availableKey)
    }

    /// Nach dem Abgleich: Preise von Listen, die nicht mehr geteilt sind (aus
    /// dem Haushalt entfernt, Liste gelöscht), verschwinden vom Gerät.
    func keep(lists: Set<UUID>) {
        #if DEBUG
        if isDemo { return }
        #endif
        let keys = Set(lists.map(SyncFormat.key))
        let kept = prizes.filter { entry in
            keys.contains(String(entry.key.prefix { $0 != "/" }))
        }
        guard kept.count != prizes.count else { return }
        prizes = kept
        persist()
    }

    #if DEBUG
    /// Für Bildschirmfotos ohne Konto (siehe `ChoreDemo`); wird nicht gespeichert.
    func useDemo(_ values: [String: String]) {
        isDemo = true
        isAvailable = true
        prizes = values
    }
    #endif

    private func persist() {
        #if DEBUG
        if isDemo { return }
        #endif
        defaults.set(prizes, forKey: Self.prizesKey)
        defaults.set(isAvailable, forKey: Self.availableKey)
    }

    private static func text(of error: Error) -> String {
        if let error = error as? PostgrestError {
            return [error.code, error.message].compactMap { $0 }.joined(separator: " ")
        }
        return error.localizedDescription
    }
}
