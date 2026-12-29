import SwiftUI

/// Rezeptbücher und Rezepte im Haushalt (#26). Geteilt wird nur ein ganzes
/// Buch, wie bei den Listen. Ohne Konto oder solange der Server keine
/// Rezepte kennt, ist nichts geteilt.
enum SharedRecipes {
    /// Haushalt, in dem ein Buch oder Rezept liegt; nil heißt persönlich.
    static func household(of id: UUID) -> UUID? {
        SyncCoordinator.shared.recipeHouseholds[id]
    }

    static func isShared(_ id: UUID) -> Bool {
        household(of: id) != nil
    }

    /// Ob sich Bücher teilen lassen: angemeldet und der Server kennt Rezepte.
    static var canShare: Bool {
        BackendClient.isSignedIn && SyncCoordinator.shared.recipesAvailable
    }

    /// Text für das Löschen: Bei geteilten verschwindet es für alle.
    static func deletionNote(for id: UUID, kind: String) -> String {
        isShared(id) ? " \(kind) ist geteilt: Es verschwindet damit für alle im Haushalt." : ""
    }
}

/// Welche Bücher ein Rezept haben kann. Ein Rezept liegt entweder in
/// persönlichen Büchern oder in den Büchern eines Haushalts; der Server nimmt
/// keinen Eintrag an, der Bereiche mischt.
///
/// - Ein neues Rezept bekommt den Bereich seines Buchs: Wer ein Haushaltsbuch
///   wählt, legt es für den Haushalt an (der Abgleich lädt es dorthin hoch).
/// - Ein vorhandenes Rezept bleibt in seinem Bereich. Ein persönliches kommt
///   in den Haushalt, indem man sein Buch teilt.
enum RecipeBookScopes {
    /// Auswahl nach dem Antippen eines Buchs. Gehört es zu einem anderen
    /// Bereich als die bisherige Auswahl, ersetzt es sie.
    static func toggling(_ book: UUID, in selection: Set<UUID>, household: (UUID) -> UUID?) -> Set<UUID> {
        if selection.contains(book) { return selection.subtracting([book]) }
        let scope = household(book)
        return selection.filter { household($0) == scope }.union([book])
    }

    /// Bücher, die der Editor anbietet: für ein neues Rezept alle, für ein
    /// vorhandenes nur die seines Bereichs.
    static func selectable(
        _ books: [RecipeBook], recipe: UUID?, household: (UUID) -> UUID?
    ) -> [RecipeBook] {
        guard let recipe else { return books }
        let scope = household(recipe)
        return books.filter { household($0.id) == scope }
    }

    /// Rezepte eines Buchs, die auch in anderen Büchern liegen: Beim Teilen
    /// fallen sie dort heraus.
    static func recipesAlsoElsewhere(book: UUID, memberships: [RecipeBookMembership]) -> Int {
        let inBook = Set(memberships.filter { $0.bookID == book }.map(\.recipeID))
        return Set(memberships.filter { $0.bookID != book && inBook.contains($0.recipeID) }.map(\.recipeID)).count
    }
}

// MARK: - Teilen

/// Ein Rezeptbuch, das der Haushalt bekommen soll.
struct RecipeBookShareRequest: Identifiable, Equatable {
    let id: UUID
    let name: String
    let recipeCount: Int
    /// Wie viele seiner Rezepte auch in anderen Büchern liegen.
    let alsoElsewhere: Int

    /// Was beim Teilen geschieht, vorher angesagt.
    var message: String {
        let recipes = recipeCount == 1 ? "seinem Rezept" : "seinen \(recipeCount) Rezepten"
        var text = "Alle Mitglieder sehen \"\(name)\" mit \(recipes) und dürfen sie ändern; Favoriten gelten "
            + "für alle. Dein persönliches Buch wird durch das geteilte ersetzt."
        if alsoElsewhere == 1 {
            text += " Ein Rezept daraus liegt auch in einem anderen Buch und fällt dort heraus."
        } else if alsoElsewhere > 1 {
            text += " \(alsoElsewhere) Rezepte daraus liegen auch in anderen Büchern und fallen dort heraus."
        }
        return text + " Verlässt du den Haushalt später, bleibt das Buch dort und ist nicht mehr bei dir."
    }
}

/// Fragt nach dem Haushalt und teilt das Rezeptbuch (wie bei den Listen).
private struct RecipeBookShareDialog: ViewModifier {
    @Binding var request: RecipeBookShareRequest?
    /// Bekommt die neue ID: Das geteilte Buch ersetzt das persönliche.
    let onShared: (UUID) -> Void
    @State private var service = HouseholdService.shared
    @State private var resultMessage: String?
    @State private var showsNoHousehold = false

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                "Rezeptbuch teilen", isPresented: Binding(get: { request != nil && !service.households.isEmpty },
                                                          set: { if !$0 { request = nil } }),
                titleVisibility: .visible, presenting: request
            ) { request in
                ForEach(service.households) { household in
                    Button("Mit \(household.name) teilen") {
                        Task {
                            if let shared = await service.shareRecipeBook(request.id, into: household.id) {
                                onShared(shared)
                                resultMessage = "\"\(request.name)\" wird jetzt mit \(household.name) geteilt."
                            } else {
                                resultMessage = service.errorMessage ?? "Das Teilen hat nicht geklappt."
                            }
                        }
                    }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: { request in
                Text(request.message)
            }
            .alert("Rezeptbuch teilen", isPresented: Binding(get: { resultMessage != nil },
                                                             set: { if !$0 { resultMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(resultMessage ?? "") }
            .alert("Kein Haushalt", isPresented: $showsNoHousehold) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Lege zuerst unter Profil › Haushalt und Konto einen Haushalt an und lade jemanden ein.")
            }
            .task(id: request) {
                guard request != nil else { return }
                await service.load()
                if service.households.isEmpty {
                    if service.loadFailed {
                        resultMessage = "Der Haushalt konnte nicht geladen werden. Bist du online?"
                    } else {
                        showsNoHousehold = true
                    }
                    request = nil
                }
            }
    }
}

/// Kleines Symbol hinter dem Namen eines geteilten Rezeptbuchs.
struct SharedRecipeBookBadge: View {
    let bookID: UUID

    var body: some View {
        if SharedRecipes.isShared(bookID) {
            Image(systemName: "person.2.fill")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Geteilt mit deinem Haushalt")
        }
    }
}

extension View {
    func recipeBookShareDialog(
        request: Binding<RecipeBookShareRequest?>, onShared: @escaping (UUID) -> Void
    ) -> some View {
        modifier(RecipeBookShareDialog(request: request, onShared: onShared))
    }
}
