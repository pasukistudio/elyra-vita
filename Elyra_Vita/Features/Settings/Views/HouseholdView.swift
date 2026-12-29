import SwiftData
import SwiftUI

/// Haushalt in den Einstellungen: anlegen, jemanden einladen, mit einem Code
/// beitreten, verlassen. Geteilte Listen sieht jedes Mitglied und darf sie ändern.
struct HouseholdView: View {
    /// Code aus einem Einladungslink: Die Ansicht fragt nach, eingelöst wird
    /// er erst nach „Beitreten“.
    var linkCode: String?
    /// Nach dem Beitreten oder Abbrechen über den Link.
    var onLinkHandled: () -> Void = {}

    @Query(sort: \UserSettings.updatedAt, order: .reverse) private var profiles: [UserSettings]
    @State private var service = HouseholdService.shared
    @State private var newName = ""
    @State private var code = ""
    @State private var invitation: (household: UUID, code: String)?
    @State private var confirmation: Confirmation?
    @State private var askToJoin = false
    @State private var joinedMessage: String?

    private enum Confirmation: Identifiable {
        case leave(HouseholdService.Household)
        case delete(HouseholdService.Household)
        case remove(HouseholdService.Member, HouseholdService.Household)

        var id: String {
            switch self {
            case let .leave(h): "leave-\(h.id)"
            case let .delete(h): "delete-\(h.id)"
            case let .remove(m, h): "remove-\(m.id)-\(h.id)"
            }
        }
    }

    var body: some View {
        Form {
            ForEach(service.households) { household in
                Section {
                    ForEach(household.members) { member in
                        HStack {
                            Label(member.name, systemImage: member.isOwner ? "crown.fill" : "person.fill")
                            Spacer()
                            if member.isOwner {
                                Text("Besitzer").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            if household.isOwner, !member.isMe {
                                // Ohne Rolle: Sie nähme die Zeile schon vor der Rückfrage heraus, und die Liste stürzt ab.
                                Button("Entfernen") { confirmation = .remove(member, household) }
                                    .tint(.red)
                            }
                        }
                    }
                    if household.isOwner {
                        Button("Einladungscode erzeugen", systemImage: "person.badge.plus") {
                            Task {
                                if let created = await service.invite(to: household.id) {
                                    invitation = (household.id, created)
                                }
                            }
                        }
                        if let invitation, invitation.household == household.id {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(invitation.code)
                                    .font(.system(.body, design: .monospaced).weight(.semibold))
                                    .textSelection(.enabled)
                                ShareLink(item: InvitationLink.shareText(for: invitation.code)
                                    ?? "Mein Einladungscode für Elyra Vita: \(invitation.code)") {
                                    Label("Einladung teilen", systemImage: "square.and.arrow.up")
                                }
                                Text("Der Link öffnet die App direkt. 7 Tage gültig, einmal einlösbar.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        Button("Haushalt löschen", systemImage: "trash", role: .destructive) {
                            confirmation = .delete(household)
                        }
                    } else {
                        Button("Haushalt verlassen", role: .destructive) { confirmation = .leave(household) }
                    }
                } header: {
                    Text(household.name)
                } footer: {
                    Text("Teile eine Liste in Aufgaben oder Einkauf: oben auf den Namen der Liste tippen, dann „Im Haushalt teilen“. Alle Mitglieder sehen sie und dürfen sie ändern. Ein Name erscheint, wenn du in deinem Profil einen eingetragen hast.")
                }
            }

            if service.loadFailed, service.households.isEmpty {
                Section {
                    Label("Der Haushalt konnte nicht geladen werden. Bist du online?", systemImage: "wifi.slash")
                    Button("Erneut versuchen") { Task { await service.load() } }
                }
            } else if service.households.isEmpty {
                Section {
                    TextField("Name, z. B. Zuhause", text: $newName)
                    Button("Haushalt anlegen") {
                        Task { await service.create(name: newName); newName = "" }
                    }
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty || service.isWorking)
                } header: {
                    Text("Neuer Haushalt")
                } footer: {
                    Text("Ein Haushalt verbindet dich mit anderen Personen, damit ihr Listen zusammen nutzt.")
                }
            }

            if !service.households.isEmpty, PushRegistration.shared.offersListNews {
                Section {
                    ListNewsToggle()
                } header: {
                    Text("Mitteilungen")
                } footer: {
                    Text(ListNewsToggle.footer)
                }
            }

            Section {
                TextField("Einladungscode oder Link", text: $code)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Beitreten") {
                    Task { if await join(code) { code = "" } }
                }
                .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty || service.isWorking)
            } header: {
                Text("Mit Code beitreten")
            }

            if let joinedMessage {
                Section { Label(joinedMessage, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            }
            if let message = service.errorMessage {
                Section { Text(message).font(.footnote).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Haushalt")
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if service.isWorking { ProgressView() } }
        .task {
            // Erst laden: Der Name geht nur hoch, wenn es einen Haushalt gibt.
            await service.load()
            await service.updateOwnName(profiles.first?.name ?? "")
        }
        .onAppear { if linkCode != nil { askToJoin = true } }
        .alert("Haushalt beitreten?", isPresented: $askToJoin) {
            Button("Abbrechen", role: .cancel) { onLinkHandled() }
            Button("Beitreten") {
                guard let linkCode else { return }
                Task {
                    await join(linkCode)
                    onLinkHandled()
                }
            }
        } message: {
            Text("Du wurdest in einen Haushalt eingeladen. Danach nutzt ihr geteilte Listen zusammen und die Mitglieder sehen deinen Namen. Bist du schon in einem Haushalt, bleibt der bestehen.")
        }
        .confirmationDialog(
            "Sicher?", isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            titleVisibility: .visible, presenting: confirmation
        ) { item in
            switch item {
            case let .leave(household):
                Button("Verlassen", role: .destructive) { Task { await service.leave(household) } }
            case let .delete(household):
                Button("Haushalt löschen", role: .destructive) { Task { await service.delete(household) } }
            case let .remove(member, household):
                Button("\(member.name) entfernen", role: .destructive) {
                    Task { await service.removeMember(member.id, from: household) }
                }
            }
        } message: { item in
            switch item {
            case .leave: Text("Die geteilten Listen verschwinden von diesem Gerät. Die anderen behalten sie, deine früher persönlichen Listen sind dann nur noch dort.")
            case .delete: Text("Alle geteilten Listen werden für alle Mitglieder gelöscht. Das lässt sich nicht rückgängig machen.")
            case let .remove(member, _): Text("\(member.name) sieht die geteilten Listen nicht mehr.")
            }
        }
    }

    /// Löst den Code ein und zeigt, was passiert ist.
    @discardableResult
    private func join(_ input: String) async -> Bool {
        joinedMessage = nil
        switch await service.join(code: input) {
        case let .joined(name):
            joinedMessage = name.map { "Du bist „\($0)“ beigetreten." } ?? "Du bist dem Haushalt beigetreten."
            return true
        case let .alreadyMember(name):
            joinedMessage = name.map { "Du bist schon Mitglied in „\($0)“." } ?? "Du bist schon Mitglied in diesem Haushalt."
            return true
        case .failed:
            return false
        }
    }
}
