import Foundation
import Observation
import OSLog
import Supabase

/// Haushalt am Server: anlegen, einladen, beitreten, verlassen und Listen teilen.
@MainActor
@Observable
final class HouseholdService {
    static let shared = HouseholdService()

    struct Member: Identifiable, Equatable {
        let id: UUID
        var name: String
        var isOwner: Bool
        var isMe: Bool
    }

    struct Household: Identifiable, Equatable {
        let id: UUID
        var name: String
        var members: [Member]
        var isOwner: Bool { members.contains { $0.isMe && $0.isOwner } }
    }

    enum ListKind: String {
        case shopping, todo
    }

    private(set) var households: [Household] = []
    private(set) var isWorking = false
    /// Das letzte Laden ist gescheitert (zum Beispiel ohne Netz): "keine Haushalte" wäre dann falsch.
    private(set) var loadFailed = false
    var errorMessage: String?

    @ObservationIgnored private let logger = Logger(subsystem: "de.pasukistudio.elyra-vita", category: "Household")
    private var client: SupabaseClient { BackendClient.shared }

    // MARK: - Laden

    /// So oft werden Haushalte und Namen nach einem Abgleich höchstens neu
    /// geladen (der Abgleich selbst läuft in den Aufgaben alle 45 Sekunden).
    static let refreshInterval: TimeInterval = 5 * 60

    /// Zuletzt erfolgreich geladen; für die Drosselung.
    @ObservationIgnored private var lastLoadedAt: Date?
    /// Letzter gescheiterter Versuch, den Namen zu senden (Name und Zeit).
    @ObservationIgnored private var lastFailedName: (name: String, at: Date)?
    @ObservationIgnored private let nameDefaults: UserDefaults

    init(nameDefaults: UserDefaults = .standard) {
        self.nameDefaults = nameDefaults
    }

    func load() async {
        guard BackendClient.isConfigured, let me = client.auth.currentSession?.user.id else {
            households = []
            return
        }
        loadFailed = false
        await run { try await self.fetchHouseholds(me: me) }
        if errorMessage != nil { loadFailed = true }
    }

    /// Lädt Haushalte und Mitglieder. Ohne lesbare Profile bleiben die Namen
    /// „Mitglied“; der Fehler steht dann im Protokoll.
    private func fetchHouseholds(me: UUID) async throws {
        struct HouseholdRow: Decodable { let id: UUID; let name: String }
        struct MemberRow: Decodable { let household_id: UUID; let user_id: UUID; let role: String }
        struct ProfileRow: Decodable { let id: UUID; let display_name: String }

        let rows: [HouseholdRow] = try await client.from("households").select("id,name").execute().value
        let members: [MemberRow] = try await client.from("household_members")
            .select("household_id,user_id,role").execute().value
        var profiles: [ProfileRow] = []
        do {
            profiles = try await client.from("profiles").select("id,display_name").execute().value
        } catch {
            logger.error("Namen der Mitglieder nicht geladen: \(error.localizedDescription)")
        }
        households = Self.households(rows: rows.map { ($0.id, $0.name) },
                                     members: members.map { ($0.household_id, $0.user_id, $0.role) },
                                     names: Dictionary(profiles.map { ($0.id, $0.display_name) }, uniquingKeysWith: { first, _ in first }),
                                     me: me)
        lastLoadedAt = .now
    }

    static func households(
        rows: [(id: UUID, name: String)],
        members: [(household: UUID, user: UUID, role: String)],
        names: [UUID: String],
        me: UUID
    ) -> [Household] {
        rows.map { row in
            let mine = members.filter { $0.household == row.id }.map { member in
                Member(
                    id: member.user,
                    name: member.user == me ? "Du" : (names[member.user].flatMap { $0.isEmpty ? nil : $0 } ?? "Mitglied"),
                    isOwner: member.role == "owner",
                    isMe: member.user == me
                )
            }
            .sorted { ($0.isOwner ? 0 : 1, $0.name) < ($1.isOwner ? 0 : 1, $1.name) }
            return Household(id: row.id, name: row.name, members: mine)
        }
        .sorted { $0.name < $1.name }
    }

    /// Nach jedem Abgleich: Haushalte höchstens alle fünf Minuten neu laden
    /// (beim Start und beim Zurückkehren in die App sofort), damit neue Namen
    /// ohne Neustart erscheinen, und den eigenen Namen senden, wenn nötig.
    /// Läuft im Hintergrund: keine Meldung in der Oberfläche, Fehler ins Protokoll.
    func refreshAfterSync(ownName: String, force: Bool, now: Date = .now) async {
        guard BackendClient.isConfigured, let me = client.auth.currentSession?.user.id else { return }
        if !isWorking, Self.isReloadDue(lastLoadedAt: lastLoadedAt, now: now, force: force) {
            do {
                try await fetchHouseholds(me: me)
                loadFailed = false
            } catch {
                logger.error("Haushalte nicht neu geladen: \(error.localizedDescription)")
            }
        }
        await sendOwnNameIfNeeded(ownName, me: me, now: now, retryNow: false)
    }

    static func isReloadDue(lastLoadedAt: Date?, now: Date, force: Bool) -> Bool {
        guard !force, let lastLoadedAt else { return true }
        return now.timeIntervalSince(lastLoadedAt) >= refreshInterval
    }

    /// Setzt den eigenen Namen, den die anderen Mitglieder sehen (aus dem Profil der App).
    func updateOwnName(_ name: String) async {
        guard BackendClient.isConfigured, let me = client.auth.currentSession?.user.id else { return }
        await sendOwnNameIfNeeded(name, me: me, now: .now, retryNow: true)
    }

    /// Sendet den Namen nur, wenn er sich seit dem letzten Erfolg geändert hat
    /// und das Konto in einem Haushalt ist. Nach einem Fehler wartet der
    /// nächste automatische Versuch mit demselben Namen fünf Minuten.
    private func sendOwnNameIfNeeded(_ name: String, me: UUID, now: Date, retryNow: Bool) async {
        let upload = OwnNameUpload(defaults: nameDefaults)
        guard !households.isEmpty, let trimmed = upload.nameToSend(name, user: me) else { return }
        if !retryNow, let failed = lastFailedName, failed.name == trimmed,
           now.timeIntervalSince(failed.at) < Self.refreshInterval { return }
        struct ProfileRow: Encodable { let id: UUID; let display_name: String }
        do {
            try await client.from("profiles")
                .upsert(ProfileRow(id: me, display_name: trimmed), onConflict: "id", returning: .minimal)
                .execute()
            upload.markSent(trimmed, user: me)
            lastFailedName = nil
        } catch {
            lastFailedName = (trimmed, now)
            logger.error("Eigener Name nicht gesendet: \(error.localizedDescription)")
        }
    }

    // MARK: - Anlegen, einladen, beitreten

    func create(name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await run {
            struct NewHousehold: Encodable { let id: UUID; let name: String }
            try await self.client.from("households")
                .insert(NewHousehold(id: UUID(), name: trimmed), returning: .minimal)
                .execute()
        }
        await load()
    }

    /// Erzeugt einen Einladungscode (7 Tage gültig, einmal einlösbar).
    func invite(to household: UUID) async -> String? {
        var code: String?
        await run {
            code = try await self.client
                .rpc("create_invitation", params: ["target_household": household.uuidString.lowercased()])
                .execute().value
        }
        return code
    }

    enum JoinOutcome: Equatable {
        /// Beigetreten; der Name, sobald der Haushalt geladen ist.
        case joined(name: String?)
        /// Schon Mitglied: Der Server lässt alles, wie es ist, der Code ist aber verbraucht.
        case alreadyMember(name: String?)
        case failed
    }

    /// Löst einen Code ein (aus dem Feld oder einem Einladungslink). Prüft ihn
    /// vorher, damit offensichtlich falsche Eingaben keinen Fehlversuch kosten.
    /// Mehrere Haushalte sind erlaubt; die bisherigen bleiben.
    func join(code input: String) async -> JoinOutcome {
        guard let code = InvitationLink.code(fromInput: input) else {
            errorMessage = "Das ist kein gültiger Einladungscode. Er hat 32 Zeichen aus Ziffern und den Buchstaben a bis f."
            return .failed
        }
        let before = Set(households.map(\.id))
        var joinedID: UUID?
        await run {
            let id: UUID? = try await self.client.rpc("accept_invitation", params: ["code": code]).execute().value
            if id == nil {
                self.errorMessage = "Der Code ist ungültig, abgelaufen oder schon eingelöst. Bitte um eine neue Einladung."
            } else {
                joinedID = id
            }
        }
        guard let joinedID else { return .failed }
        await load()
        await SyncCoordinator.shared.syncIfSignedIn()
        let name = households.first { $0.id == joinedID }?.name
        return before.contains(joinedID) ? .alreadyMember(name: name) : .joined(name: name)
    }

    // MARK: - Verlassen, entfernen, löschen

    func leave(_ household: Household) async {
        guard let me = client.auth.currentSession?.user.id else { return }
        await removeMember(me, from: household)
    }

    func removeMember(_ user: UUID, from household: Household) async {
        await run {
            try await self.client.from("household_members")
                .delete()
                .eq("household_id", value: household.id.uuidString.lowercased())
                .eq("user_id", value: user.uuidString.lowercased())
                .execute()
        }
        // Wer selbst austritt, soll die Preise dieses Haushalts nicht behalten.
        if user == client.auth.currentSession?.user.id, errorMessage == nil { ChorePrizes.shared.clear() }
        await load()
        await SyncCoordinator.shared.syncIfSignedIn()
    }

    func delete(_ household: Household) async {
        await run {
            try await self.client.from("households")
                .delete()
                .eq("id", value: household.id.uuidString.lowercased())
                .execute()
        }
        if errorMessage == nil { ChorePrizes.shared.clear() }
        await load()
        await SyncCoordinator.shared.syncIfSignedIn()
    }

    // MARK: - Teilen

    /// Teilt eine persönliche Liste in den Haushalt. Vorher wird abgeglichen,
    /// damit der Server den aktuellen Inhalt kopiert. Die Kopie hat eine neue
    /// ID; wer die Liste gerade zeigt, zeigt danach die Kopie.
    func share(_ kind: ListKind, listID: UUID, into household: UUID) async -> Bool {
        await SyncCoordinator.shared.syncIfSignedIn()
        var shared = false
        await run {
            let copy: UUID = try await self.client.rpc("share_list", params: [
                "kind": kind.rawValue,
                "source_list": listID.uuidString.lowercased(),
                "target_household": household.uuidString.lowercased(),
            ]).execute().value
            ListSelection.replace(listID, with: copy)
            shared = true
        }
        if shared { await SyncCoordinator.shared.syncIfSignedIn() }
        return shared
    }

    /// Teilt ein persönliches Rezeptbuch samt seiner Rezepte in den Haushalt
    /// (`share_recipe_book`). Vorher wird abgeglichen, damit der Server den
    /// aktuellen Inhalt kopiert. Liefert die ID des neuen Buchs.
    func shareRecipeBook(_ bookID: UUID, into household: UUID) async -> UUID? {
        await SyncCoordinator.shared.syncIfSignedIn()
        var shared: UUID?
        await run {
            shared = try await self.client.rpc("share_recipe_book", params: [
                "source_book": bookID.uuidString.lowercased(),
                "target_household": household.uuidString.lowercased(),
            ]).execute().value
        }
        if shared != nil { await SyncCoordinator.shared.syncIfSignedIn() }
        return shared
    }

    // MARK: -

    private func run(_ work: @escaping () async throws -> Void) async {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try await work()
        } catch {
            logger.error("Haushalt: \(error.localizedDescription)")
            errorMessage = Self.message(for: error)
        }
    }

    private static func message(for error: Error) -> String {
        let text = error.localizedDescription
        if text.contains("too many failed attempts") { return "Zu viele falsche Codes. Bitte in 15 Minuten noch einmal." }
        if text.contains("account required") { return "Dafür brauchst du ein Konto. Melde dich zuerst an." }
        if text.contains("recipe book not found") {
            return "Das Rezeptbuch ist noch nicht abgeglichen, nicht mehr da oder schon geteilt."
        }
        if text.contains("list not found") { return "Die Liste ist nicht mehr da oder schon geteilt." }
        if text.contains("too many recipe books") {
            return "Im Haushalt ist kein Platz mehr: Es sind höchstens 200 Rezeptbücher möglich."
        }
        if text.contains("too many recipes") {
            return "Im Haushalt ist kein Platz mehr: Es sind höchstens 5.000 Rezepte möglich."
        }
        return text
    }
}

// MARK: - Eigener Name

/// Merkt sich je Konto den zuletzt erfolgreich gesendeten Namen, damit er nur
/// nach einer Änderung (oder wenn er nie ankam) wieder hochgeht.
struct OwnNameUpload {
    let defaults: UserDefaults

    private static func key(_ user: UUID) -> String { "household.sentName.\(user.uuidString.lowercased())" }

    /// Der bereinigte Name, wenn er gesendet werden muss; sonst nil.
    func nameToSend(_ name: String, user: UUID) -> String? {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxLength))
        guard !trimmed.isEmpty, defaults.string(forKey: Self.key(user)) != trimmed else { return nil }
        return trimmed
    }

    func markSent(_ name: String, user: UUID) {
        defaults.set(name, forKey: Self.key(user))
    }

    /// Die Datenbank begrenzt den Namen nicht; mehr zeigt keine Ansicht.
    static let maxLength = 80
}
