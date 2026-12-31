import CryptoKit
import Foundation

/// Was dieses Gerät vom Server weiß: der Stand des Änderungszählers und je
/// Zeile ein Fingerabdruck des zuletzt abgeglichenen Inhalts.
struct SyncState: Codable, Equatable {
    /// Bis zu dieser Nummer ist alles heruntergeladen.
    var cursor = 0
    /// "Tabelle/ID" zum Fingerabdruck der Zeile beim letzten Abgleich.
    var fingerprints: [String: String] = [:]
    var lastSyncAt: Date?
    /// "Tabelle/ID" eines Eintrags zur ID seiner Liste (des ersten Elternteils),
    /// solange er bekannt ist. Damit weiß der Abgleich auch nach dem Löschen, zu
    /// welcher Liste er gehörte. Weitere Eltern stehen unter
    /// "Tabelle/ID|Spalte" (siehe `parentKey`).
    var parents: [String: String] = [:]
    /// Zeilen, die zu einem anderen Konto gehören: bleiben hier, nichts davon
    /// geht hoch.
    var ignored: Set<String> = []
    /// Stand des Änderungszählers je Haushalt (Haushalt-ID); persönlich steht in `cursor`.
    var householdCursors: [String: Int] = [:]
    /// "Tabelle/ID" zur ID des Haushalts, zu dem die Zeile gehört. Fehlt eine
    /// Zeile hier, ist sie persönlich.
    var householdOf: [String: String] = [:]
    /// Stand der Fingerabdrücke: 0 = ohne die Spalten der Haushaltspunkte (frühere
    /// Versionen, oder der Server kennt sie noch nicht), 1 = mit ihnen, 2 = dazu
    /// mit den mehreren Wochentagen (`weekdays`), 3 = dazu mit der Anzahl je
    /// Woche oder Monat (`times_per_period`), 4 = dazu mit dem Abstand bei
    /// „bei Bedarf“ (`cooldown_minutes`), 5 = dazu mit dem Kennzeichen
    /// „einmalig“ (`once`), 6 = dazu mit Symbol und Farbe einer Aufgabe
    /// (`symbol_name`, `color_name`).
    var format = 0
    /// Stand des Änderungszählers für die Erledigungen je Haushalt. Eigener
    /// Zähler, weil sie später dazukamen und einmal ab 0 geladen werden.
    var completionCursors: [String: Int] = [:]
    /// Zeilen, die beim Umstieg auf Format 1 hier geändert und noch nicht
    /// hochgeladen waren: Sie bekommen die Punkte-Spalten vom Server, bevor sie
    /// hochgehen, damit sie dort keine Wiederholung überschreiben.
    var pendingPointsMerge: Set<String> = []
    /// Dasselbe beim Umstieg von Format 1 auf 2: Diese Zeilen bekommen die
    /// Auswahl der Wochentage vom Server, bevor sie hochgehen.
    var pendingWeekdaysMerge: Set<String> = []
    /// Dasselbe beim Umstieg auf Format 3: Diese Zeilen bekommen die Anzahl
    /// vom Server, bevor sie hochgehen.
    var pendingTimesMerge: Set<String> = []
    /// Dasselbe beim Umstieg auf Format 4: Diese Zeilen bekommen den Plan
    /// „bei Bedarf“ vom Server, bevor sie hochgehen.
    var pendingOnDemandMerge: Set<String> = []
    /// Dasselbe beim Umstieg auf Format 5: Diese Zeilen bekommen den Plan
    /// „einmalig“ vom Server, bevor sie hochgehen.
    var pendingOnceMerge: Set<String> = []
    /// Beim Umstieg auf Format 6: alle Aufgaben, bis sie einmal mit Symbol und
    /// Farbe neu geladen sind. Bei ihnen gilt die Wahl von hier, sonst die vom Server.
    var pendingStyleMerge: Set<String> = []
    /// Ob der Server das Auslassen einer Runde kennt (`skip_task`, Spalte
    /// `task_completions.skipped`). Ändert keine Fingerabdrücke: Ausgelassene
    /// Runden kommen als Erledigungen mit 0 Punkten.
    var skippingAvailable = false
    /// Stand des Änderungszählers je Tabellengruppe außer den Listen:
    /// "Gruppe/Bereich" zur Nummer, Bereich ist die Haushalt-ID oder
    /// `personalScope`. Fehlt ein Eintrag, beginnt die Gruppe bei 0.
    var groupCursors: [String: Int] = [:]
    /// Ob der Server Rezepte und Rezeptbücher kennt. Einmal bekannt, bleibt es so.
    var recipesAvailable = false
    /// Ob der erste Abgleich der Rezepte ohne Duplikate (`RecipeFirstMerge`)
    /// für dieses Konto auf diesem Gerät gelaufen ist.
    var recipesMerged = false
    /// Ob der Server Gewohnheiten kennt und wieder löschen kann. Einmal bekannt, bleibt es so.
    var habitsAvailable = false
    /// Wonach dafür gefragt wurde: 1 = Tabelle `habits` (frühere
    /// Entwicklungsversionen), 2 = Tabelle `habit_sync`. Ein älteres Ja gilt nicht mehr.
    private var habitsProbe = Self.currentHabitsProbe
    /// Zu welcher Nummer des Servers (`HabitSyncStatus.epoch`) gehört, was hier
    /// über die Gewohnheiten steht.
    var habitsEpoch: Int?
    /// Ob beim letzten Lauf Gewohnheiten abgeglichen werden durften (die Person
    /// hat zugestimmt). Maßgeblich ist `HabitSyncConsent`; jeder Lauf setzt es neu.
    var habitsEnabled = false
    /// Ob der erste Abgleich der Gewohnheiten ohne Duplikate (`HabitFirstMerge`)
    /// für dieses Konto auf diesem Gerät gelaufen ist.
    var habitsMerged = false
    /// Die Paare dieses ersten Abgleichs (lokale ID zu Server-ID), solange er
    /// nicht fertig ist. Nach einem Abbruch gelten dieselben.
    var habitMergePlan: [String: String]?
    /// Haken, die dieses Gerät selbst zurückgenommen und gemeldet hat, bis die
    /// Meldung vom Server zurückkommt ("Tabelle/ID"). So gilt sie nicht als
    /// Zurücknehmen auf einem anderen Gerät.
    var sentUnchecks: Set<String> = []
    /// Ob dieses Gerät seit dem Einschalten einmal alles gemeldet hat, was es an
    /// Gewohnheiten und Haken hatte. Bis dahin entfernt keine Löschmarke etwas:
    /// Es liegt vielleicht nur noch hier.
    var habitsReported = false
    /// Rezepte, Bücher und Gewohnheiten, die beim letzten Hochladen hier bleiben mussten:
    /// "Bereich/Tabelle/Grund" zur Anzahl (`SyncKeptLocal`). Für die Meldung
    /// in den Einstellungen.
    var keptLocal: [String: Int] = [:]

    /// Ob dieser Stand einmal mit dem verglichen wurde, was hier liegt
    /// (`SyncOwnership`). Frühere Versionen konnten ihn beim Abmelden ohne die
    /// Zeilen dazu liegen lassen.
    var isReconciled = false

    /// Aktueller Stand der Fingerabdrücke.
    static let currentFormat = 6
    private static let currentHabitsProbe = 2
    /// Bereich der persönlichen Zeilen in `groupCursors`.
    static let personalScope = "personal"

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cursor = try container.decodeIfPresent(Int.self, forKey: .cursor) ?? 0
        fingerprints = try container.decodeIfPresent([String: String].self, forKey: .fingerprints) ?? [:]
        lastSyncAt = try container.decodeIfPresent(Date.self, forKey: .lastSyncAt)
        parents = try container.decodeIfPresent([String: String].self, forKey: .parents) ?? [:]
        ignored = try container.decodeIfPresent(Set<String>.self, forKey: .ignored) ?? []
        householdCursors = try container.decodeIfPresent([String: Int].self, forKey: .householdCursors) ?? [:]
        householdOf = try container.decodeIfPresent([String: String].self, forKey: .householdOf) ?? [:]
        format = try container.decodeIfPresent(Int.self, forKey: .format) ?? 0
        completionCursors = try container.decodeIfPresent([String: Int].self, forKey: .completionCursors) ?? [:]
        pendingPointsMerge = try container.decodeIfPresent(Set<String>.self, forKey: .pendingPointsMerge) ?? []
        pendingWeekdaysMerge = try container.decodeIfPresent(Set<String>.self, forKey: .pendingWeekdaysMerge) ?? []
        pendingTimesMerge = try container.decodeIfPresent(Set<String>.self, forKey: .pendingTimesMerge) ?? []
        skippingAvailable = try container.decodeIfPresent(Bool.self, forKey: .skippingAvailable) ?? false
        pendingOnDemandMerge = try container.decodeIfPresent(Set<String>.self, forKey: .pendingOnDemandMerge) ?? []
        pendingOnceMerge = try container.decodeIfPresent(Set<String>.self, forKey: .pendingOnceMerge) ?? []
        pendingStyleMerge = try container.decodeIfPresent(Set<String>.self, forKey: .pendingStyleMerge) ?? []
        groupCursors = try container.decodeIfPresent([String: Int].self, forKey: .groupCursors) ?? [:]
        recipesAvailable = try container.decodeIfPresent(Bool.self, forKey: .recipesAvailable) ?? false
        recipesMerged = try container.decodeIfPresent(Bool.self, forKey: .recipesMerged) ?? false
        let probe = try container.decodeIfPresent(Int.self, forKey: .habitsProbe) ?? 1
        habitsAvailable = try probe == Self.currentHabitsProbe
            && container.decodeIfPresent(Bool.self, forKey: .habitsAvailable) ?? false
        habitsEpoch = try container.decodeIfPresent(Int.self, forKey: .habitsEpoch)
        habitsEnabled = try container.decodeIfPresent(Bool.self, forKey: .habitsEnabled) ?? false
        habitsMerged = try container.decodeIfPresent(Bool.self, forKey: .habitsMerged) ?? false
        habitMergePlan = try container.decodeIfPresent([String: String].self, forKey: .habitMergePlan)
        sentUnchecks = try container.decodeIfPresent(Set<String>.self, forKey: .sentUnchecks) ?? []
        habitsReported = try container.decodeIfPresent(Bool.self, forKey: .habitsReported) ?? false
        keptLocal = try container.decodeIfPresent([String: Int].self, forKey: .keptLocal) ?? [:]
        isReconciled = try container.decodeIfPresent(Bool.self, forKey: .isReconciled) ?? false
    }

    // MARK: Gruppen

    /// Gruppen, die dieses Gerät mit dem Server abgleicht. Die Listen immer,
    /// die übrigen erst, wenn der Server sie kennt, Gewohnheiten dazu nur mit Zustimmung.
    var syncedGroups: [SyncTableGroup] {
        SyncTableGroup.allCases.filter(isSynced)
    }

    /// Die abgeglichenen Gruppen eines Bereichs (`household` nil: persönlich).
    /// Gruppen nur für die Person fehlen in den Haushalts-Durchläufen.
    func syncedGroups(household: String?) -> [SyncTableGroup] {
        syncedGroups.filter { household == nil || !$0.isPersonalOnly }
    }

    func isSynced(_ group: SyncTableGroup) -> Bool {
        switch group {
        case .lists: true
        case .recipes: recipesAvailable
        case .habits: habitsAvailable && habitsEnabled
        }
    }

    /// Bis zu dieser Nummer sind die Zeilen der Gruppe im Bereich geladen
    /// (`household` nil: persönlich).
    func cursor(of group: SyncTableGroup, household: String?) -> Int {
        switch group {
        case .lists: household.map { householdCursors[$0] ?? 0 } ?? cursor
        default: groupCursors[Self.groupCursorKey(group, household)] ?? 0
        }
    }

    mutating func setCursor(_ value: Int, of group: SyncTableGroup, household: String?) {
        switch group {
        case .lists:
            if let household { householdCursors[household] = value } else { cursor = value }
        default:
            groupCursors[Self.groupCursorKey(group, household)] = value
        }
    }

    /// Haushalte, für die ein Zählerstand einer Gruppe gespeichert ist.
    var householdsWithGroupCursors: Set<String> {
        Set(groupCursors.keys.compactMap { key in
            let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
            return parts.count == 2 && parts[1] != Self.personalScope ? parts[1] : nil
        })
    }

    /// Vergisst die Zählerstände aller Gruppen für einen Haushalt.
    mutating func forgetGroupCursors(household: String) {
        for group in SyncTableGroup.allCases {
            groupCursors[Self.groupCursorKey(group, household)] = nil
        }
    }

    /// Gewohnheiten, die dieses Konto auf dem Server hat oder hatte ("Tabelle/ID").
    var syncedHabitKeys: Set<String> { Set(fingerprints.keys.filter(Self.isHabit)) }

    /// Ob der Schlüssel eine Gewohnheit nennt (kein Haken).
    static func isHabit(_ key: String) -> Bool { key.hasPrefix("\(SyncTable.habits.rawValue)/") }

    /// Lädt eine Gruppe in allen Bereichen noch einmal ab 0. Die Bereiche selbst bleiben bekannt.
    mutating func restartCursors(of group: SyncTableGroup) {
        switch group {
        case .lists:
            cursor = 0
            householdCursors = householdCursors.mapValues { _ in 0 }
        default:
            for key in groupCursors.keys where key.hasPrefix("\(group.rawValue)/") { groupCursors[key] = 0 }
        }
    }

    /// Der Server hat die Gewohnheiten gelöscht: Was dieses Gerät von ihnen dort
    /// wusste, gilt nicht mehr. Ein späteres Einschalten beginnt wie beim ersten
    /// Mal. `ignored` bleibt: Das gehört einem anderen Konto und geht nie hoch.
    mutating func forgetHabits() {
        let tables = SyncTableGroup.habits.tables
        func isHabit(_ key: String) -> Bool { tables.contains { key.hasPrefix("\($0.rawValue)/") } }
        fingerprints = fingerprints.filter { !isHabit($0.key) }
        parents = parents.filter { !isHabit($0.key) }
        householdOf = householdOf.filter { !isHabit($0.key) }
        keptLocal = keptLocal.filter { entry in !tables.contains { entry.key.contains("/\($0.rawValue)/") } }
        groupCursors[Self.groupCursorKey(.habits, nil)] = nil
        habitsMerged = false
        habitMergePlan = nil
        sentUnchecks = []
        habitsReported = false
        habitsEpoch = nil
        habitsEnabled = false
    }

    private static func groupCursorKey(_ group: SyncTableGroup, _ household: String?) -> String {
        "\(group.rawValue)/\(household ?? personalScope)"
    }

    // MARK: Eltern

    /// Wo die ID eines Elternteils steht: das erste unter dem Schlüssel des
    /// Eintrags selbst (wie bisher bei den Listen), weitere mit der Spalte dahinter.
    static func parentKey(_ key: String, _ parent: SyncParent, of table: SyncTable) -> String {
        table.parents.first == parent ? key : "\(key)|\(parent.column)"
    }

    /// Merkt sich die Eltern einer Zeile, soweit sie in ihr stehen.
    mutating func rememberParents(of table: SyncTable, id: String, row: SyncRow) {
        let key = Self.key(table, id)
        for parent in table.parents {
            if let value = row.uuid(parent.column) {
                parents[Self.parentKey(key, parent, of: table)] = SyncFormat.key(value)
            }
        }
    }

    /// Die gemerkten Eltern eines Eintrags (auch nach dem Löschen hier).
    func rememberedParents(of table: SyncTable, id: String) -> [(table: SyncTable, id: String)] {
        let key = Self.key(table, id)
        return table.parents.compactMap { parent in
            parents[Self.parentKey(key, parent, of: table)].map { (parent.table, $0) }
        }
    }

    mutating func forgetParents(of table: SyncTable, id: String) {
        let key = Self.key(table, id)
        parents[key] = nil
        for parent in table.parents {
            parents[Self.parentKey(key, parent, of: table)] = nil
        }
    }

    /// Ob die Fingerabdrücke die Spalten der Haushaltspunkte enthalten.
    var includesPoints: Bool { format >= 1 }

    /// Ob der Server mehrere Wochentage kennt und die Fingerabdrücke sie enthalten.
    var includesWeekdays: Bool { format >= 2 }

    /// Ob der Server die Anzahl je Woche oder Monat kennt und die Fingerabdrücke sie enthalten.
    var includesTimes: Bool { format >= 3 }

    /// Ob der Server „bei Bedarf“ kennt und die Fingerabdrücke den Abstand enthalten.
    var includesOnDemand: Bool { format >= 4 }

    /// Ob der Server „einmalig“ kennt und die Fingerabdrücke das Kennzeichen enthalten.
    var includesOnce: Bool { format >= 5 }

    /// Ob der Server Symbol und Farbe einer Aufgabe kennt und die Fingerabdrücke sie enthalten.
    var includesTaskStyle: Bool { format >= 6 }

    static func key(_ table: SyncTable, _ id: String) -> String {
        "\(table.rawValue)/\(id)"
    }
}

/// Fingerabdruck einer Zeile: gleicher Inhalt, gleicher Wert.
nonisolated enum SyncFingerprint {
    /// Einmal angelegt statt je Zeile; dieselben Einstellungen wie bisher.
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return encoder
    }()
    private static let hexDigits = Array("0123456789abcdef".utf8)

    static func of(_ row: SyncRow) -> String {
        let data = (try? encoder.encode(row)) ?? Data()
        // Kleingeschriebenes Hex wie `String(format: "%02x")`, ohne Formatieren je Byte.
        var hex: [UInt8] = []
        hex.reserveCapacity(64)
        for byte in SHA256.hash(data: data) {
            hex.append(hexDigits[Int(byte >> 4)])
            hex.append(hexDigits[Int(byte & 0x0f)])
        }
        return String(decoding: hex, as: UTF8.self)
    }
}

/// Zu welchem Konto eine Zeile gehört, auch wenn dessen Abgleichstand sie
/// nicht kennt (`SyncOwnership`). So lädt kein anderes Konto sie hoch, und das
/// eigene darf wieder.
struct SyncRowOwners: Codable, Equatable {
    /// "Tabelle/ID" zur ID des Kontos.
    private(set) var ids: [String: String] = [:]
    /// Beim letzten Abmelden wurde alles festgehalten: Was hier fehlt, ist
    /// danach entstanden und gehört nicht dem früheren Konto.
    var isComplete = false

    /// Einmal vergeben, bleibt es dabei.
    mutating func add(_ keys: Set<String>, to user: UUID) {
        ids.merge(keys.map { ($0, SyncFormat.key(user)) }) { existing, _ in existing }
    }

    mutating func remove(where isGone: (_ key: String, _ owner: String) -> Bool) {
        ids = ids.filter { !isGone($0.key, $0.value) }
    }
}

/// Eine Datei je Konto, damit ein Kontowechsel nichts vermischt.
struct SyncStateStore {
    let url: URL
    /// Wem die lokalen Daten zuletzt gehörten (eine Datei für das ganze Gerät).
    let ownerURL: URL

    init(user: UUID, directory: URL? = nil) {
        let base = directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        url = base.appendingPathComponent("SyncState-\(SyncFormat.key(user)).json")
        ownerURL = base.appendingPathComponent("SyncOwner.txt")
    }

    /// Die Abgleichstände der anderen Konten auf diesem Gerät.
    func otherStates() -> [SyncState] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil
        )) ?? []
        return files
            .filter {
                $0.lastPathComponent.hasPrefix("SyncState-") && $0.pathExtension == "json"
                    && $0.lastPathComponent != url.lastPathComponent
            }
            .compactMap { try? JSONDecoder().decode(SyncState.self, from: Data(contentsOf: $0)) }
    }

    func owner() -> String? {
        try? String(contentsOf: ownerURL, encoding: .utf8)
    }

    func saveOwner(_ user: UUID) throws {
        try FileManager.default.createDirectory(
            at: ownerURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data(SyncFormat.key(user).utf8).write(to: ownerURL, options: .atomic)
    }

    func load() -> SyncState {
        guard let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(SyncState.self, from: data) else { return SyncState() }
        return state
    }

    func save(_ state: SyncState) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try JSONEncoder().encode(state).write(to: url, options: .atomic)
    }

    /// Zeilen früherer Konten, die auch nach dem Löschen eines Kontos für alle
    /// weiteren tabu bleiben.
    private var foreignURL: URL {
        ownerURL.deletingLastPathComponent().appendingPathComponent("SyncForeign.json")
    }

    func foreign() -> Set<String> {
        guard let data = try? Data(contentsOf: foreignURL),
              let keys = try? JSONDecoder().decode(Set<String>.self, from: data) else { return [] }
        return keys
    }

    func saveForeign(_ keys: Set<String>) throws {
        guard !keys.isEmpty else { return }
        try FileManager.default.createDirectory(
            at: foreignURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try JSONEncoder().encode(foreign().union(keys)).write(to: foreignURL, options: .atomic)
    }

    func removeForeign(_ keys: Set<String>) throws {
        let before = foreign()
        let rest = before.subtracting(keys)
        if rest != before { try JSONEncoder().encode(rest).write(to: foreignURL, options: .atomic) }
    }

    private var rowOwnersURL: URL {
        ownerURL.deletingLastPathComponent().appendingPathComponent("SyncRowOwners.json")
    }

    func rowOwners() -> SyncRowOwners {
        guard let data = try? Data(contentsOf: rowOwnersURL),
              let owners = try? JSONDecoder().decode(SyncRowOwners.self, from: data) else { return SyncRowOwners() }
        return owners
    }

    func updateRowOwners(_ change: (inout SyncRowOwners) -> Void) throws {
        let before = rowOwners()
        var owners = before
        change(&owners)
        guard owners != before else { return }
        try FileManager.default.createDirectory(
            at: rowOwnersURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try JSONEncoder().encode(owners).write(to: rowOwnersURL, options: .atomic)
    }

    /// Vergisst den Stand dieses Kontos und wem die lokalen Daten gehörten.
    /// Wirft, wenn etwas davon liegen bleibt: Ohne die Zeilen dazu wäre das gefährlich.
    func remove() throws {
        for url in [url, ownerURL] where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }
}
