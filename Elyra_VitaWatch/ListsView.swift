import SwiftUI

/// Einkaufslisten oder To-do-Listen: Liste wählen, dann Einträge abhaken.
struct ListsView: View {
    @Environment(WatchWeightStore.self) private var store
    let kind: WatchListKind

    private var title: String { kind == .shopping ? "Einkauf" : "Aufgaben" }

    var body: some View {
        let groups = store.lists.groups(kind)
        List {
            if groups.isEmpty {
                Text(kind == .shopping ? "Noch keine Einkaufsliste." : "Noch keine To-do-Liste.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if groups.count == 1, let only = groups.first {
                ItemRows(group: only, kind: kind)
            } else {
                ForEach(groups) { group in
                    NavigationLink {
                        List { ItemRows(group: group, kind: kind) }
                            .navigationTitle(group.name)
                    } label: {
                        HStack(spacing: 8) {
                            WatchIconTile(
                                systemImage: kind == .shopping ? "cart.fill" : "checklist",
                                color: kind == .shopping ? VitaPalette.shopping : VitaPalette.tasks
                            )
                            Text(group.name).lineLimit(1)
                            Spacer()
                            Text("\(group.items.filter { !$0.isDone }.count)")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .watchCard()
                }
            }
            WatchStandLabel()
        }
        .navigationTitle(groups.count == 1 ? (groups.first?.name ?? title) : title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Die Einträge einer Liste. Zeigt immer den aktuellen Stand der Uhr.
private struct ItemRows: View {
    @Environment(WatchWeightStore.self) private var store
    let group: WatchListGroup
    let kind: WatchListKind

    var body: some View {
        let current = store.lists.groups(kind).first(where: { $0.id == group.id }) ?? group
        if current.items.isEmpty {
            Text("Die Liste ist leer.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        ForEach(current.items) { item in
            Button { store.lists.toggle(item, kind: kind) } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.title)
                            .strikethrough(item.isDone)
                            .foregroundStyle(item.isDone ? .secondary : .primary)
                            .lineLimit(2)
                        if let detail = item.detail, !item.isDone {
                            Text(detail).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    WatchCheckmark(isDone: item.isDone)
                }
            }
            .watchCard()
            .accessibilityValue(item.isDone ? "erledigt" : "offen")
        }
    }
}
