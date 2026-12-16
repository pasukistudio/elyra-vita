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

    private let logger = Logger(subsystem: "de.pasukistudio.elyra-vita", category: "Household")
    private var client: SupabaseClient { BackendClient.shared }

    // MARK: - Laden

    func load() async {
        guard BackendClient.isConfigured, let me = client.auth.currentSession?.user.id else {
            households = []
            return
        }
        loadFailed = false
        await run {
            struct HouseholdRow: Decodable { let id: UUID; let name: String }
            struct MemberRow: Decodable { let household_id: UUID; let user_id: UUID; let role: String }
            struct ProfileRow: Decodable { let id: UUID; let display_name: String }

            let rows: [HouseholdRow] = try await self.client.from("households").select("id,name").execute().value
            let members: [MemberRow] = try await self.client.from("household_members")
                .select("household_id,user_id,role").execute().value
            let profiles: [ProfileRow] = (try? await self.client.from("profiles")
                .select("id,display_name").execute().value) ?? []
            let names = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0.display_name) })

            self.households = rows.map { row in
                let mine = members.filter { $0.household_id == row.id }.map { member in
                    Member(
                        id: member.user_id,
                        name: member.user_id == me ? "Du" : (names[member.user_id].flatMap { $0.isEmpty ? nil : $0 } ?? "Mitglied"),
                        isOwner: member.role == "owner",
                        isMe: member.user_id == me
                    )
                }
                .sorted { ($0.isOwner ? 0 : 1, $0.name) < ($1.isOwner ? 0 : 1, $1.name) }
                return Household(id: row.id, name: row.name, members: mine)
            }
            .sorted { $0.name < $1.name }
        }
        if errorMessage != nil { loadFailed = true }
    }

    /// Setzt den eigenen Namen, den die anderen Mitglieder sehen (aus dem Profil der App).
    func updateOwnName(_ name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, BackendClient.isConfigured,
              let me = client.auth.currentSession?.user.id else { return }
        struct ProfileRow: Encodable { let id: UUID; let display_name: String }
        _ = try? await client.from("profiles")
            .upsert(ProfileRow(id: me, display_name: trimmed), returning: .minimal)
            .execute()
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

    /// Löst einen Code ein. Gibt true zurück, wenn der Beitritt geklappt hat.
    func join(code: String) async -> Bool {
        var joined = false
        await run {
            let id: UUID? = try await self.client.rpc("accept_invitation", params: ["code": code]).execute().value
            if id == nil {
                self.errorMessage = "Der Code ist ungültig oder abgelaufen."
            } else {
                joined = true
            }
        }
        if joined {
            await load()
            await SyncCoordinator.shared.syncIfSignedIn()
        }
        return joined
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
    /// damit der Server den aktuellen Inhalt kopiert.
    func share(_ kind: ListKind, listID: UUID, into household: UUID) async -> Bool {
        await SyncCoordinator.shared.syncIfSignedIn()
        var shared = false
        await run {
            let _: UUID = try await self.client.rpc("share_list", params: [
                "kind": kind.rawValue,
                "source_list": listID.uuidString.lowercased(),
                "target_household": household.uuidString.lowercased(),
            ]).execute().value
            shared = true
        }
        if shared { await SyncCoordinator.shared.syncIfSignedIn() }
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
        if text.contains("too many failed attempts") { return "Zu viele Fehlversuche. Bitte später noch einmal." }
        if text.contains("account required") { return "Dafür brauchst du ein Konto." }
        if text.contains("list not found") { return "Die Liste ist nicht mehr da oder schon geteilt." }
        return text
    }
}
