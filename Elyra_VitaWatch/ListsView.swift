import SwiftUI

/// Einkaufslisten oder To-do-Listen: Liste wählen, dann Einträge über den
/// Kreis abhaken. Ein Tipp auf die Zeile öffnet das Detail.
struct ListsView: View {
    @Environment(WatchWeightStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var opened: ListDetailRoute?
    let kind: WatchListKind

    private var title: String { kind == .shopping ? "Einkauf" : "Aufgaben" }

    var body: some View {
        let groups = store.lists.groups(kind)
        List {
            if store.lists.state == nil {
                Text("Noch nicht geladen. Öffne Elyra Vita auf dem iPhone.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if groups.isEmpty {
                Text(kind == .shopping ? "Noch keine Einkaufsliste." : "Noch keine Aufgabenliste.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if groups.count == 1, let only = groups.first {
                // Eine einzige Liste: Der Name stünde nur doppelt über den Einträgen.
                ItemRows(group: only, kind: kind, opened: $opened)
            } else {
                ForEach(groups) { group in
                    NavigationLink {
                        GroupList(group: group, kind: kind)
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
        .navigationDestination(item: $opened) { ListDetailView(route: $0, kind: kind) }
    }
}

/// Eine von mehreren Listen, mit eigenem Detail.
private struct GroupList: View {
    let group: WatchListGroup
    let kind: WatchListKind
    @State private var opened: ListDetailRoute?

    var body: some View {
        List {
            ItemRows(group: group, kind: kind, opened: $opened)
            WatchStandLabel()
        }
        .navigationTitle(group.name)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $opened) { ListDetailView(route: $0, kind: kind) }
    }
}

/// Was ein Tipp auf eine Zeile öffnet.
enum ListDetailRoute: Hashable {
    case item(UUID)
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
        // Versehentlich abgehakt: unter „Erledigt heute“ den eigenen Haken antippen.
        .confirmationDialog(
            "Haken zurücknehmen?",
            isPresented: Binding(
                get: { store.lists.askingUndo != nil },
                set: { if !$0 { store.lists.askingUndo = nil } }
            ),
            titleVisibility: .visible,
            presenting: store.lists.askingUndo
        ) { question in
            Button("Zurücknehmen", role: .destructive) { store.lists.undo(question) }
            Button("Abbrechen", role: .cancel) {}
        } message: { question in
            Text("„\(question.title)“ von \(question.tick.at.formatted(date: .omitted, time: .shortened)) Uhr. "
                + (question.tick.points == 1 ? "Der Punkt geht weg." : "Die \(question.tick.points) Punkte gehen weg."))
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
    @Binding var opened: ListDetailRoute?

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
            choreSection("Einmalig", sections.once)
            choreSection("Bei Bedarf", sections.onDemand)
            doneTodaySection(sections.doneToday)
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
    private func choreSection(_ title: String, _ rows: [ShownChore], doneToday: Bool = false) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) {
                    ChoreRow(chore: $0, inDoneToday: doneToday,
                             periodInSection: title == "Diese Woche" || title == "Diesen Monat")
                }
            } header: {
                SectionTitle(text: title)
            }
        }
    }

    /// „Erledigt heute“: eine Zeile je Haken, sobald das iPhone die Haken schickt.
    @ViewBuilder
    private func doneTodaySection(_ rows: [ShownChore]) -> some View {
        if !rows.isEmpty {
            Section {
                // Erst die eigenen Haken, dann die der anderen je Person beisammen.
                let entries = rows
                    .flatMap { chore in chore.ticks.map { (chore: chore, tick: $0) } }
                    .sorted { WatchChoreTick.precedes($0.tick, $1.tick) }
                ForEach(entries, id: \.tick.id) { TickRow(chore: $0.chore, tick: $0.tick) }
                ForEach(rows.filter(\.ticks.isEmpty)) { ChoreRow(chore: $0, inDoneToday: true) }
            } header: {
                SectionTitle(text: "Erledigt heute")
            }
        }
    }

    private func itemRow(_ item: WatchListItem) -> some View {
        WatchCheckRow(
            check: WatchCheckButton(isDone: item.isDone, title: item.title) { store.lists.toggle(item, kind: kind) },
            accessibilityValue: item.isDone ? "erledigt" : item.detail.map { "offen, \($0)" } ?? "offen",
            open: { opened = .item(item.id) }
        ) {
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title)
                    .strikethrough(item.isDone)
                    .foregroundStyle(item.isDone ? .secondary : .primary)
                    .lineLimit(3)
                    .minimumScaleFactor(0.85)
                if let detail = item.detail, !item.isDone {
                    Text(detail).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .watchCard()
    }
}

/// Ein Eintrag groß, mit Zusatzinfo und großem Knopf. Danach zurück zur Liste.
private struct ListDetailView: View {
    @Environment(WatchWeightStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let route: ListDetailRoute
    let kind: WatchListKind

    var body: some View {
        switch route {
        case .item(let id):
            if let item = store.lists.groups(kind).lazy.flatMap(\.items).first(where: { $0.id == id }) {
                itemDetail(item)
            } else {
                gone
            }
        }
    }

    private func itemDetail(_ item: WatchListItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(item.title)
                    .font(.headline)
                    .lineLimit(5)
                    .minimumScaleFactor(0.8)
                if let detail = item.detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Text(item.isDone ? "Erledigt" : "Offen")
                    .font(.footnote)
                    .foregroundStyle(item.isDone ? Color.accentColor : .secondary)
                WatchDetailCheckButton(title: item.isDone ? "Zurücknehmen" : "Abhaken", isDone: item.isDone) {
                    store.lists.toggle(item, kind: kind)
                    dismiss()
                }
                .padding(.top, 4)
            }
        }
        .navigationTitle(kind == .shopping ? "Einkauf" : "Aufgabe")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var gone: some View {
        Text("Diesen Eintrag gibt es nicht mehr.")
            .font(.footnote)
            .foregroundStyle(.secondary)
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
/// Bei Bedarf: unter „Bei Bedarf“ immer offen, unter „Erledigt heute“ abgehakt.
private struct ChoreRow: View {
    @Environment(WatchWeightStore.self) private var store
    let chore: ShownChore
    /// Die Zeile steht unter „Erledigt heute“.
    var inDoneToday = false
    /// Der Abschnitt nennt den Zeitraum schon („Diese Woche“): dann reicht „1/2“.
    var periodInSection = false
    private var points: String {
        chore.item.points == 1 ? "1 Punkt" : "\(chore.item.points) Punkte"
    }
    /// Kurz für die kleine Uhr: „+3“ statt „3 Punkte“ (VoiceOver liest es aus).
    private var shortPoints: String { "+\(chore.item.points)" }

    /// Heute erledigt, wie diese Zeile es zeigt.
    private var doneToday: Bool { chore.isOnDemand ? inDoneToday : chore.isDoneToday }
    private var isDimmed: Bool {
        chore.availableFrom != nil || (chore.isDone && !doneToday)
    }
    private var showsCheck: Bool { chore.isDone || doneToday }
    private var celebrates: Bool { store.lists.justConfirmed == chore.id && !(chore.isOnDemand && inDoneToday) }

    var body: some View {
        Button {
            if chore.isOnDemand, inDoneToday {
                store.lists.refuse("„\(chore.item.title)“ ist heute schon erledigt.")
            } else {
                store.lists.complete(chore)
            }
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(chore.item.title)
                        .foregroundStyle(showsCheck || isDimmed ? .secondary : .primary)
                        .lineLimit(3)
                        .minimumScaleFactor(0.85)
                    detail
                        .font(.caption2)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                // Warten steht an der Stelle des Kreises, gleich breit: die Zeile springt nicht.
                Group {
                    if chore.isPending {
                        Image(systemName: "iphone.radiowaves.left.and.right")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .symbolEffect(.pulse)
                    } else {
                        WatchCheckmark(isDone: showsCheck)
                            .symbolEffect(.bounce, value: showsCheck)
                            .opacity(chore.availableFrom != nil ? 0.5 : 1)
                    }
                }
                .frame(width: 22)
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
        } else if doneToday {
            Text("Erledigt · \(shortPoints)").foregroundStyle(Color.accentColor)
        } else if chore.isOnDemand {
            Text(shortPoints).foregroundStyle(.secondary)
        } else if chore.isDone {
            // x-mal pro Woche/Monat erreicht oder für diese Runde erledigt.
            Text(chore.item.progress.map(shortProgress) ?? "Erledigt").foregroundStyle(.secondary)
        } else if let from = chore.availableFrom {
            Text("\(from) · \(shortPoints)").foregroundStyle(.secondary)
        } else {
            let label = chore.item.progress.map(shortProgress) ?? chore.label.text
            Text("\(Text(label).foregroundStyle(dueColor).fontWeight(chore.label.urgency == .upcoming ? .regular : .semibold)) · \(shortPoints)")
                .foregroundStyle(.secondary)
        }
    }

    /// „1 von 2 diese Woche“ → „1/2“ im Abschnitt „Diese Woche“, sonst „1/2 diese Woche“.
    private func shortProgress(_ progress: String) -> String {
        guard let match = progress.firstMatch(of: /^(\d+) von (\d+)\s*(.*)$/) else { return progress }
        let fraction = "\(match.1)/\(match.2)"
        let rest = String(match.3)
        return periodInSection || rest.isEmpty ? fraction : "\(fraction) \(rest)"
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
        if doneToday { return "heute erledigt, \(points)" }
        if chore.isOnDemand { return "bei Bedarf, \(points)" }
        if chore.isDone { return "erledigt" }
        if let from = chore.availableFrom { return "abhaken geht \(from), \(points)" }
        return "\(chore.label.accessibilityText), \(points)"
    }
}

/// Ein Haken „bei Bedarf“ von heute: wer, wann, Punkte. Den eigenen nimmt
/// Antippen nach einer Rückfrage zurück.
private struct TickRow: View {
    @Environment(WatchWeightStore.self) private var store
    let chore: ShownChore
    let tick: WatchChoreTick

    private var time: String { tick.at.formatted(date: .omitted, time: .shortened) }
    private var undoing: Bool { store.lists.isUndoing(tick) }

    var body: some View {
        Button {
            if tick.canUndo, !undoing {
                store.lists.askingUndo = ChoreUndoQuestion(tick: tick, taskID: chore.id, title: chore.item.title)
            } else if undoing {
                store.lists.refuse("Das iPhone nimmt den Haken gerade zurück.")
            } else if tick.name != "Du" {
                store.lists.refuse("Zurücknehmen kann nur, wer abgehakt hat.")
            } else {
                store.lists.refuse("Zurücknehmen geht nur in den ersten 48 Stunden.")
            }
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(chore.item.title)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .minimumScaleFactor(0.85)
                    Group {
                        if undoing {
                            Text("Wartet aufs iPhone").foregroundStyle(.secondary)
                        } else {
                            Text("\(tick.name) · \(time) · \(Text("+\(tick.points)").foregroundStyle(Color.accentColor))")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    .font(.caption2)
                    .lineLimit(2)
                }
                Spacer(minLength: 0)
                Group {
                    if undoing {
                        Image(systemName: "iphone.radiowaves.left.and.right")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .symbolEffect(.pulse)
                    } else {
                        WatchCheckmark(isDone: true)
                    }
                }
                .frame(width: 22)
            }
        }
        .watchCard()
        .accessibilityLabel(chore.item.title)
        .accessibilityValue(undoing
            ? "wird zurückgenommen, wartet aufs iPhone"
            : "erledigt von \(tick.name == "Du" ? "dir" : tick.name) um \(time), plus \(tick.points)")
        .accessibilityHint(tick.canUndo && !undoing ? "Haken zurücknehmen" : "")
    }
}
