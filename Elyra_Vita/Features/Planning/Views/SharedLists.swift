import SwiftUI

/// Ob eine Liste mit einem Haushalt geteilt ist. Ohne Konto nie.
enum SharedLists {
    static func isShared(_ id: UUID) -> Bool {
        SyncCoordinator.shared.sharedListIDs.contains(id)
    }
}

/// Kleines Symbol hinter dem Namen einer geteilten Liste.
struct SharedListBadge: View {
    let listID: UUID

    var body: some View {
        if SharedLists.isShared(listID) {
            Image(systemName: "person.2.fill")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Geteilt mit deinem Haushalt")
        }
    }
}
