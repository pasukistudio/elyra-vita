import SwiftUI

/// Ob eine Liste mit einem Haushalt geteilt ist. Ohne Konto (Release-Build) nie.
enum SharedLists {
    static func isShared(_ id: UUID) -> Bool {
        #if DEBUG
        SyncCoordinator.shared.sharedListIDs.contains(id)
        #else
        false
        #endif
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

// MARK: - VitaListHeader

/// Kopf einer Aufgaben- oder Einkaufsliste auf der Planungsseite: Symbolkachel in
/// der Bereichsfarbe, Name mit Teilen-Kennzeichen, rechts der Stand. Darunter
/// optional ein Fortschrittsbalken (Einkauf). Bei großer Schrift steht der Stand
/// unter dem Namen.
struct VitaListHeader: View {
    let title: String
    let systemImage: String
    let color: Color
    let detail: String
    let listID: UUID
    /// 0…1; ohne Wert kein Balken.
    var progress: Double?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: VitaSpacing.small) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: VitaSpacing.medium) {
                    VitaIconTile(systemImage: systemImage, color: color)
                    name
                    Spacer(minLength: VitaSpacing.small)
                    detailText
                }
                // Bei sehr großer Schrift die Kachel über dem Namen, damit er
                // nicht mitten im Wort umbricht („Haus-halt“).
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: VitaSpacing.xSmall) {
                        VitaIconTile(systemImage: systemImage, color: color)
                        name
                        detailText
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(alignment: .top, spacing: VitaSpacing.medium) {
                        VitaIconTile(systemImage: systemImage, color: color)
                        VStack(alignment: .leading, spacing: VitaSpacing.xxSmall) {
                            name
                            detailText
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            if let progress {
                SwiftUI.ProgressView(value: min(max(progress, 0), 1))
                    .tint(color.vitaSymbolFill)
                    .animation(.smooth, value: progress)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, VitaSpacing.xxSmall)
        .accessibilityElement(children: .combine)
    }

    private var name: some View {
        HStack(spacing: VitaSpacing.xSmall) {
            Text(title)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            SharedListBadge(listID: listID)
        }
    }

    private var detailText: some View {
        Text(detail)
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
            .contentTransition(.numericText())
            .animation(.smooth, value: detail)
    }
}
