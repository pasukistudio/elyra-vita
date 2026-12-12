import SwiftUI

/// Eine Liste, die der Haushalt bekommen soll.
struct ListShareRequest: Identifiable, Equatable {
    let id: UUID
    let name: String
    let isShopping: Bool
}

extension PlanningView {
    /// Aktion "Im Haushalt teilen"; nil, solange Konto und Haushalt nicht veröffentlicht sind.
    func shareAction(id: UUID, name: String, isShopping: Bool) -> (() -> Void)? {
        #if DEBUG
        return { sharingRequest = ListShareRequest(id: id, name: name, isShopping: isShopping) }
        #else
        return nil
        #endif
    }
}

#if DEBUG
/// Fragt nach dem Haushalt und teilt die Liste.
private struct HouseholdShareDialog: ViewModifier {
    @Binding var request: ListShareRequest?
    @State private var service = HouseholdService.shared
    @State private var resultMessage: String?
    @State private var showsNoHousehold = false

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                "Liste teilen", isPresented: Binding(get: { request != nil && !service.households.isEmpty },
                                                     set: { if !$0 { request = nil } }),
                titleVisibility: .visible, presenting: request
            ) { request in
                ForEach(service.households) { household in
                    Button("Mit \(household.name) teilen") {
                        Task {
                            let kind: HouseholdService.ListKind = request.isShopping ? .shopping : .todo
                            let done = await service.share(kind, listID: request.id, into: household.id)
                            resultMessage = done
                                ? "\"\(request.name)\" wird jetzt mit \(household.name) geteilt."
                                : (service.errorMessage ?? "Das Teilen hat nicht geklappt.")
                        }
                    }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: { request in
                Text("Alle Mitglieder sehen \"\(request.name)\" und dürfen sie ändern. Deine persönliche Liste wird durch die geteilte ersetzt. Verlässt du den Haushalt später, bleibt die Liste dort und ist nicht mehr bei dir.")
            }
            .alert("Liste teilen", isPresented: Binding(get: { resultMessage != nil }, set: { if !$0 { resultMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(resultMessage ?? "") }
            .alert("Kein Haushalt", isPresented: $showsNoHousehold) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Lege zuerst unter Einstellungen > Konto > Haushalt einen Haushalt an und lade jemanden ein.")
            }
            .task(id: request) {
                guard request != nil else { return }
                await service.load()
                if service.households.isEmpty {
                    if service.loadFailed { resultMessage = "Der Haushalt konnte nicht geladen werden. Bist du online?" } else { showsNoHousehold = true }
                    request = nil
                }
            }
    }
}
#endif

extension View {
    @ViewBuilder
    func householdShareDialog(request: Binding<ListShareRequest?>) -> some View {
        #if DEBUG
        modifier(HouseholdShareDialog(request: request))
        #else
        self
        #endif
    }
}
