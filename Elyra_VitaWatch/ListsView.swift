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
                // Eine einzige Liste: Der Name stünde nur doppelt über den Einträgen.
                ItemRows(group: only, kind: kind)
            } else {
                ForEach(groups) { group in
                    NavigationLink {
                        List {
                            ItemRows(group: group, kind: kind)
                            WatchStandLabel()
                        }
                        .navigationTitle(group.name)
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

/// Die Einträge einer Liste. Zeigt immer den aktuellen Stand der Uhr.
private struct ItemRows: View {
    @Environment(WatchWeightStore.self) private var store
    let group: WatchListGroup
    let kind: WatchListKind

    var body: some View {
        let current = store.lists.groups(kind).first(where: { $0.id == group.id }) ?? group
        let chores = store.lists.chores(in: current)
        let sections = WatchChoreSections(
            chores, item: \.item, isDone: \.isDone, isOpen: \.countsAsOpen, isDoneToday: \.isDoneToday
        )
        let items = current.items.filter { !$0.isDone } + current.items.filter(\.isDone)
        if current.items.isEmpty, chores.isEmpty {
            Text("Die Liste ist leer.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else if chores.isEmpty {
            ForEach(items) { itemRow($0) }
        } else {
            // Echte Abschnitte statt eigener Trennzeilen: Die Kopfzeilen sind
            // klein und lassen keine Lücke über der ersten Aufgabe.
            Section {
                if sections.due.isEmpty {
                    Text("Nichts mehr dran.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
                ForEach(sections.due) { ChoreRow(chore: $0) }
            } header: {
                SectionTitle(text: sections.due.isEmpty ? "Heute" : "Heute · \(sections.due.count)", highlighted: !sections.due.isEmpty)
                    .accessibilityLabel(sections.due.isEmpty ? "Heute, nichts mehr dran" : "Heute, \(sections.due.count) dran")
            }
            choreSection("Diese Woche", sections.week)
            choreSection("Diesen Monat", sections.month)
            choreSection("Erledigt heute", sections.doneToday)
            choreSection("Später", sections.later)
            if !items.isEmpty {
                Section {
                    ForEach(items) { itemRow($0) }
                } header: {
                    SectionTitle(text: "Ohne Punkte")
                }
            }
        }
    }

    @ViewBuilder
    private func choreSection(_ title: String, _ rows: [ShownChore]) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) { ChoreRow(chore: $0) }
            } header: {
                SectionTitle(text: title)
            }
        }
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

/// Kopfzeile eines Abschnitts, klein wie in den Apps der Uhr.
private struct SectionTitle: View {
    let text: String
    var highlighted = false

    var body: some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(highlighted ? Color.accentColor : Color.secondary)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Eine Aufgabe mit Punkten: Fälligkeit (überfällig rot) und Punkte. Noch nicht
/// Abhakbares steht gedimmt mit „ab So“ da; solange das iPhone nicht
/// geantwortet hat, zeigt die Zeile „Wartet aufs iPhone“ statt eines Hakens.
private struct ChoreRow: View {
    @Environment(WatchWeightStore.self) private var store
    let chore: ShownChore

    private var points: String {
        chore.item.points == 1 ? "1 Punkt" : "\(chore.item.points) Punkte"
    }

    private var isDimmed: Bool { chore.availableFrom != nil || (chore.isDone && !chore.isDoneToday) }
    private var showsCheck: Bool { chore.isDone || chore.isDoneToday }
    private var celebrates: Bool { store.lists.justConfirmed == chore.id }

    var body: some View {
        Button { store.lists.complete(chore) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(chore.item.title)
                        .foregroundStyle(showsCheck || isDimmed ? .secondary : .primary)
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
                    WatchCheckmark(isDone: showsCheck)
                        .symbolEffect(.bounce, value: showsCheck)
                        .opacity(chore.availableFrom != nil ? 0.5 : 1)
                }
            }
            .overlay(alignment: .topTrailing) {
                if celebrates {
                    Text("+\(chore.item.points)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                        .offset(y: -12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .watchCard()
        .animation(.snappy, value: celebrates)
        .task(id: celebrates) {
            guard celebrates else { return }
            try? await Task.sleep(for: .seconds(1.6))
            if store.lists.justConfirmed == chore.id { store.lists.justConfirmed = nil }
        }
        .accessibilityLabel(chore.item.title)
        .accessibilityValue(accessibilityValue)
    }

    @ViewBuilder
    private var detail: some View {
        if chore.isPending {
            Text("Wartet aufs iPhone").foregroundStyle(.secondary)
        } else if chore.isDoneToday {
            Text("Erledigt · +\(chore.item.points)").foregroundStyle(Color.accentColor)
        } else if chore.isDone {
            // x-mal pro Woche/Monat erreicht oder für diese Runde erledigt.
            Text(chore.item.progress ?? "Erledigt").foregroundStyle(.secondary)
        } else if let from = chore.availableFrom {
            Text("\(from) · \(points)").foregroundStyle(.secondary)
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
        if chore.isDoneToday { return "heute erledigt, \(points)" }
        if chore.isDone { return "erledigt" }
        if let from = chore.availableFrom { return "abhaken geht \(from), \(points)" }
        return "\(chore.label.accessibilityText), \(points)"
    }
}
