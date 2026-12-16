import SwiftUI

/// Einkaufslisten oder To-do-Listen: Liste wählen, dann Einträge abhaken.
struct ListsView: View {
    @Environment(WatchWeightStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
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
                if only.name != title {
                    ListNameHeader(name: only.name)
                }
                ItemRows(group: only, kind: kind)
            } else {
                ForEach(groups) { group in
                    NavigationLink {
                        List {
                            ListNameHeader(name: group.name)
                            ItemRows(group: group, kind: kind)
                        }
                        .navigationTitle(title)
                        .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        HStack(spacing: 8) {
                            WatchIconTile(
                                systemImage: kind == .shopping ? "cart.fill" : "checklist",
                                color: kind == .shopping ? VitaPalette.shopping : VitaPalette.tasks
                            )
                            Text(group.name)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
                                .minimumScaleFactor(0.7)
                            Spacer()
                            Text("\(store.lists.openCount(in: group))")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .watchCard()
                }
            }
            WatchStandLabel()
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Meldungen zum Abhaken mit Punkten (nicht gespeichert, noch nicht fällig …).
/// Hängt am NavigationStack, damit sie über jeder geöffneten Liste erscheint.
private struct ListNotice: ViewModifier {
    @Environment(WatchWeightStore.self) private var store

    func body(content: Content) -> some View {
        content.alert(
            store.lists.notice ?? "",
            isPresented: Binding(
                get: { store.lists.notice != nil },
                set: { if !$0 { store.lists.notice = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        }
    }
}

extension View {
    func listNotice() -> some View { modifier(ListNotice()) }
}

/// Der Listenname steht über den Einträgen: Neben der Uhrzeit würde er
/// auf kleinen Uhren abgeschnitten.
private struct ListNameHeader: View {
    let name: String

    var body: some View {
        Text(name)
            .font(.headline)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)
            .listRowBackground(Color.clear)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Die Einträge einer Liste. Zeigt immer den aktuellen Stand der Uhr.
private struct ItemRows: View {
    @Environment(WatchWeightStore.self) private var store
    let group: WatchListGroup
    let kind: WatchListKind

    var body: some View {
        let current = store.lists.groups(kind).first(where: { $0.id == group.id }) ?? group
        let chores = store.lists.chores(in: current)
        let dueChores = chores.filter { !$0.isDone && $0.countsAsOpen }
        let weekChores = Self.period("week", in: chores)
        let monthChores = Self.period("month", in: chores)
        let laterChores = chores.filter { !$0.isDone && !$0.countsAsOpen && $0.item.period == nil }
        let doneChores = chores.filter { $0.isDone && $0.item.period == nil }
        if current.items.isEmpty, chores.isEmpty {
            Text("Die Liste ist leer.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        // Fällige Aufgaben mit Punkten zuerst, dann die mit Anzahl je Woche und
        // Monat, dann kommende Runden, Erledigtes zuletzt.
        if !chores.isEmpty {
            DayDivider(title: dueChores.isEmpty ? "Heute nichts" : "Heute dran", highlighted: !dueChores.isEmpty)
        }
        ForEach(dueChores) { ChoreRow(chore: $0) }
        if !weekChores.isEmpty {
            DayDivider(title: "Diese Woche")
        }
        ForEach(weekChores) { ChoreRow(chore: $0) }
        if !monthChores.isEmpty {
            DayDivider(title: "Diesen Monat")
        }
        ForEach(monthChores) { ChoreRow(chore: $0) }
        if !laterChores.isEmpty || !doneChores.isEmpty {
            DayDivider(title: "Später")
        }
        ForEach(laterChores) { ChoreRow(chore: $0) }
        ForEach(doneChores) { ChoreRow(chore: $0) }
        if !chores.isEmpty, current.items.contains(where: { !$0.isDone }) {
            DayDivider(title: "Ohne Punkte")
        }
        ForEach(current.items.filter { !$0.isDone }) { itemRow($0) }
        ForEach(current.items.filter(\.isDone)) { itemRow($0) }
    }

    /// x-mal pro Woche/Monat, noch nicht knapp: eigene Trennung, erreichte zuletzt.
    private static func period(_ name: String, in chores: [ShownChore]) -> [ShownChore] {
        let mine = chores.filter { $0.item.period == name && !($0.countsAsOpen && !$0.isDone) }
        return mine.filter { !$0.isDone } + mine.filter(\.isDone)
    }

    private func itemRow(_ item: WatchListItem) -> some View {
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

/// Kleine Zwischenzeile mit Balken: trennt „Heute dran“ von allem anderen.
private struct DayDivider: View {
    let title: String
    var highlighted = false

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(highlighted ? Color.accentColor : Color.secondary)
                .fixedSize()
            Capsule()
                .fill(highlighted ? Color.accentColor : Color.secondary.opacity(0.4))
                .frame(height: 3)
        }
        .listRowBackground(Color.clear)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Eine Aufgabe mit Punkten: Fälligkeit (überfällig rot), Punkte und, solange
/// das iPhone nicht geantwortet hat, „Wartet aufs iPhone“ statt eines Hakens.
private struct ChoreRow: View {
    @Environment(WatchWeightStore.self) private var store
    let chore: ShownChore

    private var points: String {
        chore.item.points == 1 ? "1 Punkt" : "\(chore.item.points) Punkte"
    }

    var body: some View {
        Button { store.lists.complete(chore) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(chore.item.title)
                        .strikethrough(chore.isDone)
                        .foregroundStyle(chore.isDone ? .secondary : .primary)
                        .lineLimit(2)
                    detail
                        .font(.caption2)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                if chore.isPending {
                    Image(systemName: "iphone.radiowaves.left.and.right")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .symbolEffect(.pulse)
                } else {
                    WatchCheckmark(isDone: chore.isDone)
                }
            }
        }
        .watchCard()
        .accessibilityLabel(chore.item.title)
        .accessibilityValue(accessibilityValue)
    }

    @ViewBuilder
    private var detail: some View {
        if chore.isPending {
            Text("Wartet aufs iPhone").foregroundStyle(.secondary)
        } else if chore.isDone {
            Text("Erledigt · +\(chore.item.points)").foregroundStyle(.secondary)
        } else {
            Text("\(Text(chore.label.text).foregroundStyle(dueColor).fontWeight(chore.label.urgency == .upcoming ? .regular : .semibold)) · \(points)")
                .foregroundStyle(.secondary)
        }
    }

    private var dueColor: Color {
        switch chore.label.urgency {
        case .overdue: .red
        case .today: .accentColor
        case .upcoming: .secondary
        }
    }

    private var accessibilityValue: String {
        if chore.isPending { return "wartet aufs iPhone" }
        if chore.isDone { return "erledigt" }
        return "\(chore.label.accessibilityText), \(points)"
    }
}
