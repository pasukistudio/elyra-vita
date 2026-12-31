import SwiftUI

/// Einkaufslisten oder To-do-Listen: Liste wählen, dann Einträge über den
/// Kreis abhaken. Ein Tipp auf die Zeile öffnet das Detail.
struct ListsView: View {
    @Environment(WatchWeightStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var opened: ListDetailRoute?
    @State private var hold = ListHold()
    let kind: WatchListKind

    private var title: String { kind == .shopping ? "Einkauf" : "Aufgaben" }

    var body: some View {
        let groups = store.lists.groups(kind)
        List {
            if store.lists.state == nil {
                WatchHintCard.notLoaded(tone: kind.tone)
            } else if groups.isEmpty {
                WatchHintCard(
                    title: kind == .shopping ? "Noch keine Einkaufsliste" : "Noch keine Aufgabenliste",
                    message: "Anlegen kannst du sie auf dem iPhone.", systemImage: kind.symbol, tone: kind.tone
                )
            } else if groups.count == 1, let only = groups.first {
                // Eine einzige Liste: Der Name stünde nur doppelt über den Einträgen.
                ItemRows(group: only, kind: kind, opened: $opened, hold: $hold)
            } else {
                ForEach(groups) { group in
                    NavigationLink {
                        GroupList(group: group, kind: kind)
                    } label: {
                        HStack(spacing: 10) {
                            WatchSymbolField(systemImage: kind.symbol, tone: kind.tone)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(group.name)
                                    .font(.headline)
                                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
                                    .minimumScaleFactor(0.7)
                                Text("\(store.lists.openCount(in: group)) offen")
                                    .font(.footnote)
                                    .foregroundStyle(VitaPalette.quietText)
                            }
                        }
                        .padding(.vertical, 4)
                        .accessibilityElement(children: .combine)
                    }
                    .watchCard()
                }
            }
            if store.lists.state != nil { WatchStandLabel() }
        }
        .watchDenseList()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $opened) { ListDetailView(route: $0, kind: kind) }
        .listHold($hold)
    }
}

extension WatchListKind {
    /// Fester Ton und Symbol wie auf dem iPhone.
    var tone: VitaTone { self == .shopping ? .shopping : .tasks }
    var symbol: String { self == .shopping ? "cart.fill" : "checklist" }
}

/// Eine von mehreren Listen, mit eigenem Detail.
private struct GroupList: View {
    let group: WatchListGroup
    let kind: WatchListKind
    @State private var opened: ListDetailRoute?
    @State private var hold = ListHold()

    var body: some View {
        List {
            ItemRows(group: group, kind: kind, opened: $opened, hold: $hold)
            WatchStandLabel()
        }
        .watchDenseList()
        .navigationTitle(group.name)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $opened) { ListDetailView(route: $0, kind: kind) }
        .listHold($hold)
    }
}

/// Wo eine eben abgehakte Zeile stand: Platz in der Liste und, bei Aufgaben
/// mit Punkten, wie sie vor dem Haken aussah (für den Abschnitt).
struct ListHoldPlace {
    var index: Int
    var chore: ShownChore?
}

typealias ListHold = WatchCheckHold<ListHoldPlace>

/// Zeitgeber der Liste; Haken mit Punkten bleiben stehen, solange sie aufs
/// iPhone warten, und die Zeit beginnt neu, wenn es bestätigt.
private struct ListHoldModifier: ViewModifier {
    @Environment(WatchWeightStore.self) private var store
    @Binding var hold: ListHold

    func body(content: Content) -> some View {
        content
            .watchCheckHold($hold) {
                Set(store.lists.choreQueue.map(\.request.taskID) + store.lists.undoQueue.map(\.undo.taskID))
            }
            .onChange(of: store.lists.justConfirmed) { _, id in
                guard let id, let place = hold.place(of: id) else { return }
                hold.extend(now: .now)
                if let title = place.chore?.item.title {
                    WatchCheckAnnouncement.checked(title)
                }
            }
    }
}

extension View {
    fileprivate func listHold(_ hold: Binding<ListHold>) -> some View {
        modifier(ListHoldModifier(hold: hold))
    }
}

/// Was ein Tipp auf eine Zeile öffnet.
enum ListDetailRoute: Hashable {
    case item(UUID)
    /// Aufgabe mit Punkten; `inDoneToday`: aus „Erledigt heute“ geöffnet.
    case chore(UUID, inDoneToday: Bool)
    /// Ein Haken unter „Erledigt heute“.
    case tick(UUID)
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

/// „3 offen“ und „1 überfällig“, nebeneinander oder auf schmalen Uhren untereinander.
private struct OpenTasksSummary: View {
    let open: Int
    let overdue: Int
    /// Nur Aufgaben mit Punkten haben ein Datum.
    let canBeOverdue: Bool

    var body: some View {
        ZStack(alignment: .leading) {
            // Hält die Höhe: Sonst rutscht die Liste beim Abhaken unter dem Finger weg.
            summary(open: max(open, 1), overdue: canBeOverdue ? max(overdue, 1) : 0)
                .hidden()
            if open == 0 {
                title("Nichts mehr offen").minimumScaleFactor(0.7)
            } else if overdue > 0 {
                summary(open: open, overdue: overdue)
            } else {
                title("\(open) offen")
            }
        }
        .lineLimit(1)
    }

    private func summary(open: Int, overdue: Int) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 10) { parts(open: open, overdue: overdue) }
            VStack(alignment: .leading, spacing: 0) { parts(open: open, overdue: overdue) }
        }
    }

    @ViewBuilder
    private func parts(open: Int, overdue: Int) -> some View {
        title("\(open) offen")
        if overdue > 0 {
            WatchOverdueText(text: "\(overdue) überfällig").font(.footnote)
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.title3.bold())
            .contentTransition(.numericText(value: Double(open)))
    }
}

/// Die Einträge einer Liste. Zeigt immer den aktuellen Stand der Uhr.
private struct ItemRows: View {
    @Environment(WatchWeightStore.self) private var store
    let group: WatchListGroup
    let kind: WatchListKind
    @Binding var opened: ListDetailRoute?
    /// Eben abgehakt, stehen noch an ihrem Platz.
    @Binding var hold: ListHold

    var body: some View {
        let current = self.current
        let chores = self.chores
        let sections = WatchChoreSections(
            chores, item: \.item, isDone: { placed($0).isDone }, isOpen: { placed($0).countsAsOpen },
            isDoneToday: { placed($0).isDoneToday }
        )
        let items = hold.arranged(
            current.items.filter { !$0.isDone } + current.items.filter(\.isDone), id: \.id, isDone: \.isDone, index: \.index
        )
        if current.items.isEmpty, chores.isEmpty {
            WatchHintCard(title: "Die Liste ist leer", systemImage: kind.symbol, tone: kind.tone)
        } else if chores.isEmpty {
            header(current)
            ForEach(Array(items.enumerated()), id: \.element.id) { itemRow($0.element, index: $0.offset) }
        } else {
            header(current)
            // Echte Abschnitte statt eigener Trennzeilen: Die Kopfzeilen sind
            // klein und lassen keine Lücke über der ersten Aufgabe.
            Section {
                if sections.due.isEmpty {
                    Text("Nichts mehr dran.")
                        .font(.footnote)
                        .foregroundStyle(VitaPalette.quietText)
                        .listRowBackground(Color.clear)
                }
                ForEach(sections.due) { choreRow($0) }
            } header: {
                WatchSectionTitle(text: "Heute")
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
                    ForEach(Array(items.enumerated()), id: \.element.id) { itemRow($0.element, index: $0.offset) }
                } header: {
                    WatchSectionTitle(text: "Ohne Punkte")
                }
            }
        }
    }

    /// Dieselbe Zahl wie auf der Startseite: im Wagen oder noch offen.
    @ViewBuilder
    private func header(_ current: WatchListGroup) -> some View {
        if kind == .shopping {
            let inCart = current.items.count(where: \.isDone)
            let total = current.items.count
            WatchProgressHeader(
                title: inCart == total ? "Alles im Wagen" : "\(inCart) von \(total) im Wagen",
                done: inCart, total: total, tone: .shopping
            )
            .watchHeaderRow()
        } else {
            let open = store.lists.openCount(in: current)
            WatchHeaderCard(tone: .tasks, verticalPadding: 8) {
                OpenTasksSummary(
                    open: open, overdue: store.lists.overdueCount(in: current),
                    canBeOverdue: !(current.chores ?? []).isEmpty
                )
            }
            .animation(.smooth, value: open)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .watchHeaderRow()
        }
    }

    @ViewBuilder
    private func choreSection(_ title: String, _ rows: [ShownChore], doneToday: Bool = false) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) {
                    choreRow($0, inDoneToday: doneToday,
                             periodInSection: title == "Diese Woche" || title == "Diesen Monat")
                }
            } header: {
                WatchSectionTitle(text: title)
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
                ForEach(entries, id: \.tick.id) { TickRow(chore: $0.chore, tick: $0.tick, opened: $opened) }
                ForEach(rows.filter(\.ticks.isEmpty)) { ChoreRow(chore: $0, opened: $opened, inDoneToday: true) }
            } header: {
                WatchSectionTitle(text: "Erledigt heute")
            }
        }
    }

    /// Wie die Aufgabe einsortiert wird: gehalten wie vor dem Haken (bis das
    /// iPhone antwortet und kurz danach), sonst nach dem aktuellen Stand.
    private func placed(_ chore: ShownChore) -> ShownChore {
        guard !chore.isOnDemand else { return chore }
        return hold.placed(chore, id: chore.id, isDone: chore.isPending || chore.isDone || chore.isDoneToday) { row, place in
            place.chore ?? row
        }
    }

    private var current: WatchListGroup {
        store.lists.groups(kind).first(where: { $0.id == group.id }) ?? group
    }

    /// Gehaltene an ihrem alten Platz. Bei Bedarf rückt ohnehin nie weg.
    private var chores: [ShownChore] {
        hold.arranged(
            store.lists.chores(in: current), id: \.id,
            isDone: { $0.isDone || ($0.isDoneToday && !$0.isOnDemand) }, index: \.index
        )
    }

    private func choreRow(
        _ chore: ShownChore, inDoneToday: Bool = false, periodInSection: Bool = false
    ) -> some View {
        ChoreRow(
            chore: chore, opened: $opened, inDoneToday: inDoneToday, periodInSection: periodInSection,
            isHeld: hold.place(of: chore.id) != nil,
            heldFrom: hold.place(of: chore.id)?.chore, acceptsTap: { hold.acceptsTap(now: .now) }
        ) { checked in
            if checked {
                let index = chores.firstIndex { $0.id == chore.id } ?? 0
                hold.hold(chore.id, at: ListHoldPlace(index: index, chore: chore), now: .now)
            } else {
                hold.extend(now: .now)
            }
        }
    }

    private func itemRow(_ item: WatchListItem, index: Int) -> some View {
        WatchCheckRow(
            check: WatchCheckButton(isDone: item.isDone, title: item.title) {
                guard hold.acceptsTap(now: .now) else { return }
                store.lists.toggle(item, kind: kind)
                if item.isDone {
                    hold.release(item.id)
                } else {
                    hold.hold(item.id, at: ListHoldPlace(index: index), now: .now)
                    WatchCheckAnnouncement.checked(item.title)
                }
            },
            accessibilityValue: item.isDone ? "erledigt" : item.detail.map { "offen, \($0)" } ?? "offen",
            open: { opened = .item(item.id) }
        ) {
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title)
                    .strikethrough(item.isDone)
                    .foregroundStyle(item.isDone ? VitaPalette.quietText : .primary)
                    .lineLimit(3)
                    .minimumScaleFactor(0.85)
                if let detail = item.detail, !item.isDone {
                    Text(detail).font(.footnote).foregroundStyle(VitaPalette.quietText)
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
        case .chore(let id, let inDoneToday):
            if let chore = allChores.first(where: { $0.id == id }) {
                ChoreDetail(chore: chore, inDoneToday: inDoneToday)
            } else {
                gone
            }
        case .tick(let id):
            if let chore = allChores.first(where: { $0.ticks.contains { $0.id == id } }),
               let tick = chore.ticks.first(where: { $0.id == id }) {
                TickDetail(chore: chore, tick: tick)
            } else {
                Text("Dieser Haken ist zurückgenommen.")
                    .font(.footnote)
                    .foregroundStyle(VitaPalette.quietText)
            }
        }
    }

    private var allChores: [ShownChore] {
        store.lists.groups(kind).flatMap { store.lists.chores(in: $0) }
    }

    private func itemDetail(_ item: WatchListItem) -> some View {
        WatchDetailPage {
            WatchDetailTitle(title: item.title)
            if let detail = item.detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(VitaPalette.quietText)
            }
            Text(item.isDone ? "Erledigt" : "Offen")
                .font(.footnote)
                .foregroundStyle(item.isDone ? VitaTone.done.text : VitaPalette.quietText)
        } action: {
            WatchDetailCheckButton(title: item.isDone ? "Zurücknehmen" : "Abhaken", isDone: item.isDone, tone: kind.tone) {
                store.lists.toggle(item, kind: kind)
                dismiss()
            }
        }
        .navigationTitle(kind == .shopping ? "Einkauf" : "Aufgabe")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var gone: some View {
        Text("Diesen Eintrag gibt es nicht mehr.")
            .font(.footnote)
            .foregroundStyle(VitaPalette.quietText)
    }
}

private extension WatchChoreDay.Label {
    /// „Seit gestern dran“, „Seit 12. Dez. dran“, gleiche Worte wie auf dem iPhone.
    var overdueText: String { "\(overdueShort) dran" }
    /// „Seit gestern“: in den schmalen Zeilen der Liste.
    var overdueShort: String { "Seit \(text == "Gestern" ? "gestern" : text)" }
}

/// Zweite Zeile einer Aufgabe: Stand und Punkte nebeneinander, wenn der Platz
/// reicht, sonst untereinander. Die Punkte stehen immer im Ton der Aufgaben.
private struct ChoreStatusLine<Status: View>: View {
    var points: Int?
    /// Kürzeres Wort für dieselbe Fälligkeit, damit Aufgaben auf eine Zeile weniger passen.
    var shortOverdue: String?
    @ViewBuilder let status: Status

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                status.lineLimit(1)
                pointsText
            }
            .fixedSize()
            if let shortOverdue {
                HStack(spacing: 8) {
                    WatchOverdueText(text: shortOverdue).lineLimit(1)
                    pointsText
                }
                .fixedSize()
            }
            VStack(alignment: .leading, spacing: 0) {
                status.lineLimit(2)
                pointsText
            }
            // Auf kleinen Uhren umbrechen statt abschneiden.
            .fixedSize(horizontal: false, vertical: true)
        }
        // Immer die ganze Breite: Sonst misst die Liste die Karte für eine Zeile, und
        // neben einem umbrochenen, schmaleren Titel werden daraus doch zwei.
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var pointsText: some View {
        if let points {
            Text(points == 1 ? "1 Punkt" : "\(points) Punkte")
                .fontWeight(.semibold)
                .foregroundStyle(VitaTone.tasks.text)
                .lineLimit(1)
        }
    }
}

/// Eine Aufgabe mit Punkten: Fälligkeit (überfällig amber mit Uhr) und Punkte. Der Kreis
/// hakt ab, die Zeile öffnet das Detail. Noch nicht Abhakbares steht gedimmt
/// mit „ab So“ da; solange das iPhone nicht geantwortet hat, zeigt die Zeile
/// „Wartet aufs iPhone“ statt des Kreises.
/// Bei Bedarf: unter „Bei Bedarf“ immer offen, unter „Erledigt heute“ abgehakt.
private struct ChoreRow: View {
    @Environment(WatchWeightStore.self) private var store
    let chore: ShownChore
    @Binding var opened: ListDetailRoute?
    /// Die Zeile steht unter „Erledigt heute“.
    var inDoneToday = false
    /// Der Abschnitt nennt den Zeitraum schon („Diese Woche“): dann reicht „1 von 2“.
    var periodInSection = false
    /// Eben abgehakt, die Zeile steht noch an ihrem Platz.
    var isHeld = false
    /// Wie die Aufgabe vor dem Haken aussah: hält die Höhe der Zeile, solange sie steht.
    var heldFrom: ShownChore?
    /// Gleich nach dem Weiterrücken zählt kein Tipp (siehe `WatchCheckHold.settleTime`).
    var acceptsTap: () -> Bool = { true }
    /// Nach dem Tipp auf den Kreis: `true` abgehakt (wartet aufs iPhone),
    /// `false` schnell zurückgenommen.
    var onCheck: (Bool) -> Void = { _ in }
    private var points: String {
        chore.item.points == 1 ? "1 Punkt" : "\(chore.item.points) Punkte"
    }

    /// Heute erledigt, wie diese Zeile es zeigt.
    private var doneToday: Bool { chore.isOnDemand ? inDoneToday : chore.isDoneToday }
    private var isDimmed: Bool {
        chore.availableFrom != nil || (chore.isDone && !doneToday)
    }
    /// Die Zeile steht noch und der eigene Haken ist bestätigt: Der Kreis nimmt
    /// ohne Rückfrage zurück (nicht unter „Erledigt heute“, dort fragt der Haken).
    private var undoesRecent: Bool {
        isHeld && !inDoneToday && (chore.isDone || chore.isDoneToday) && store.lists.canUndoRecent(chore)
    }
    private var isUndoingRecent: Bool { isHeld && !inDoneToday && store.lists.isUndoingRecent(chore) }
    /// Bei Bedarf bleibt offen; nur solange die Zeile gehalten wird, zeigt der
    /// Kreis kurz den Haken.
    private var showsCheck: Bool { chore.isDone || doneToday || (chore.isOnDemand && undoesRecent) }
    private var celebrates: Bool { store.lists.justConfirmed == chore.id && !(chore.isOnDemand && inDoneToday) }

    var body: some View {
        WatchCheckRow(
            check: WatchCheckButton(
                isDone: showsCheck, title: chore.item.title, isDimmed: chore.availableFrom != nil,
                isWaiting: chore.isPending || isUndoingRecent, verb: undoesRecent ? "Zurücknehmen" : "Abhaken",
                action: check
            ),
            accessibilityValue: accessibilityValue,
            open: { opened = .chore(chore.id, inDoneToday: inDoneToday) }
        ) {
            VStack(alignment: .leading, spacing: 0) {
                Text(chore.item.title)
                    .foregroundStyle(showsCheck || isDimmed ? VitaPalette.quietText : .primary)
                    .lineLimit(3)
                    .minimumScaleFactor(0.85)
                ZStack(alignment: .topLeading) {
                    if let heldFrom, !heldFrom.isOnDemand {
                        dueLine(heldFrom)
                            .hidden()
                    }
                    detail
                }
                .font(.footnote)
            }
        }
        .overlay(alignment: .topTrailing) {
            if celebrates {
                Text("+\(chore.item.points)")
                    .font(.headline)
                    .foregroundStyle(VitaTone.tasks.text)
                    .offset(y: -12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityHidden(true)
            }
        }
        .watchCard()
        .animation(.snappy, value: celebrates)
        .task(id: celebrates) {
            guard celebrates else { return }
            try? await Task.sleep(for: .seconds(1.6))
            if store.lists.justConfirmed == chore.id { store.lists.justConfirmed = nil }
        }
    }

    /// Kreis angetippt: abhaken, oder sagen, warum nicht (das prüft `complete`).
    private func check() {
        guard acceptsTap() else { return }
        if undoesRecent {
            store.lists.undoRecent(chore)
            onCheck(false)
        } else if chore.isOnDemand, inDoneToday {
            store.lists.refuse("„\(chore.item.title)“ ist heute schon erledigt.")
        } else {
            store.lists.complete(chore)
            // Nur was jetzt aufs iPhone wartet, ist abgehakt; sonst kam ein Hinweis.
            if store.lists.choreQueue.contains(where: { $0.request.taskID == chore.id }) { onCheck(true) }
        }
    }

    @ViewBuilder
    private var detail: some View {
        let points = chore.item.points
        if chore.isPending || isUndoingRecent {
            ChoreStatusLine { quiet("Wartet aufs iPhone") }
        } else if doneToday || showsCheck && chore.isOnDemand {
            ChoreStatusLine(points: points) { Text("Erledigt").foregroundStyle(VitaTone.done.text) }
        } else if chore.isOnDemand {
            ChoreStatusLine(points: points) { EmptyView() }
        } else if chore.isDone {
            // x-mal pro Woche/Monat erreicht oder für diese Runde erledigt.
            ChoreStatusLine { quiet(chore.item.progress.map(shortProgress) ?? "Erledigt") }
        } else if let from = chore.availableFrom {
            ChoreStatusLine(points: points) { quiet(from) }
        } else {
            dueLine(chore)
        }
    }

    private func quiet(_ text: String) -> some View {
        Text(text).foregroundStyle(VitaPalette.quietText)
    }

    private func dueLine(_ chore: ShownChore) -> some View {
        ChoreStatusLine(
            points: chore.item.points, shortOverdue: chore.label.urgency == .overdue ? chore.label.text : nil
        ) { due(chore) }
    }

    /// Kürzer als auf dem iPhone: „Seit gestern“, „0 von 6, wird knapp“. Den vollen
    /// Text haben das Detail und VoiceOver. Heute
    /// braucht keinen Hinweis, die Aufgabe steht schon unter „Heute“.
    @ViewBuilder
    private func due(_ chore: ShownChore) -> some View {
        switch (chore.label.urgency, chore.item.progress) {
        case (.overdue, _):
            WatchOverdueText(text: chore.label.overdueShort)
        case (.today, let progress?):
            WatchOverdueText(text: "\(count(in: progress)), wird knapp")
        case (.today, nil):
            EmptyView()
        case (.upcoming, nil) where chore.item.isUndatedOnce:
            // „Einmalig“ steht schon im Kopf des Abschnitts.
            EmptyView()
        case (.upcoming, let progress):
            quiet(progress.map(shortProgress) ?? chore.label.text)
        }
    }

    /// „1 von 2 diese Woche“ → „1 von 2“ im Abschnitt „Diese Woche“.
    private func shortProgress(_ progress: String) -> String {
        periodInSection ? count(in: progress) : progress
    }

    private func count(in progress: String) -> String {
        progress.firstMatch(of: /^\d+ von \d+/).map { String($0.0) } ?? progress
    }

    private var accessibilityValue: String {
        if chore.isPending { return "wartet aufs iPhone" }
        if isUndoingRecent { return "wird zurückgenommen, wartet aufs iPhone" }
        if chore.isOnDemand, showsCheck, !inDoneToday { return "eben abgehakt, Zurücknehmen möglich, \(points)" }
        if doneToday { return "heute erledigt, \(points)" }
        if chore.isOnDemand { return "bei Bedarf, \(points)" }
        if chore.isDone { return "erledigt" }
        if let from = chore.availableFrom { return "abhaken geht \(from), \(points)" }
        return "\(chore.label.accessibilityText), \(points)"
    }
}

/// Ein Haken „bei Bedarf“ von heute: wer, wann, Punkte. Den eigenen nimmt
/// der Kreis nach einer Rückfrage zurück; die Zeile öffnet das Detail.
private struct TickRow: View {
    @Environment(WatchWeightStore.self) private var store
    let chore: ShownChore
    let tick: WatchChoreTick
    @Binding var opened: ListDetailRoute?

    private var time: String { tick.at.formatted(date: .omitted, time: .shortened) }
    private var undoing: Bool { store.lists.isUndoing(tick) }

    var body: some View {
        WatchCheckRow(
            check: WatchCheckButton(
                isDone: true, title: chore.item.title, isWaiting: undoing, verb: "Zurücknehmen"
            ) { store.lists.askUndo(tick, of: chore) },
            accessibilityValue: undoing
                ? "wird zurückgenommen, wartet aufs iPhone"
                : "erledigt von \(tick.name == "Du" ? "dir" : tick.name) um \(time), plus \(tick.points)",
            open: { opened = .tick(tick.id) }
        ) {
            VStack(alignment: .leading, spacing: 0) {
                Text(chore.item.title)
                    .foregroundStyle(VitaPalette.quietText)
                    .lineLimit(3)
                    .minimumScaleFactor(0.85)
                Group {
                    if undoing {
                        ChoreStatusLine { Text("Wartet aufs iPhone").foregroundStyle(VitaPalette.quietText) }
                    } else {
                        ChoreStatusLine(points: tick.points) {
                            // „Du“ immer petrol wie im Punktekampf. Die Farben der anderen
                            // hängen am Konto, das die Uhr nicht kennt.
                            Text("\(Text(tick.name).fontWeight(.semibold).foregroundStyle(tick.name == "Du" ? VitaTone.petrol.text : .primary)), \(time)")
                                .foregroundStyle(VitaPalette.quietText)
                                .monospacedDigit()
                        }
                    }
                }
                .font(.footnote)
            }
        }
        .watchCard()
    }
}

/// Eine Aufgabe mit Punkten groß: Fälligkeit, Punkte, heutige Haken und der
/// große Knopf. Was der Kreis nur mit einem Hinweis beantworten würde, steht
/// hier als gesperrter Knopf.
private struct ChoreDetail: View {
    @Environment(WatchWeightStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let chore: ShownChore
    let inDoneToday: Bool

    private var button: WatchChoreDetailButton {
        .forChore(
            isPending: chore.isPending, availableFrom: chore.availableFrom, isDone: chore.isDone,
            isDoneToday: chore.isDoneToday, isOnDemand: chore.isOnDemand, inDoneToday: inDoneToday
        )
    }

    /// Fortschritt im Zeitraum, „Bei Bedarf“, „Einmalig“ oder die Fälligkeit.
    private var when: String {
        if let progress = chore.item.progress { return progress }
        if chore.isOnDemand || chore.item.isUndatedOnce { return chore.label.text }
        return "Fällig: \(chore.label.text)"
    }

    var body: some View {
        WatchDetailPage {
            WatchDetailTitle(title: chore.item.title)
            if chore.countsAsOpen, chore.label.urgency == .overdue {
                WatchOverdueText(text: chore.label.overdueText).font(.footnote)
            } else {
                Text(when)
                    .font(.footnote)
                    .foregroundStyle(VitaPalette.quietText)
            }
            Text(chore.item.points == 1 ? "1 Punkt" : "\(chore.item.points) Punkte")
                .font(.title3.bold())
                .foregroundStyle(VitaTone.tasks.text)
            if chore.isDoneToday, chore.ticks.isEmpty, !(chore.isOnDemand && !inDoneToday) {
                Text("Heute erledigt")
                    .font(.footnote)
                    .foregroundStyle(VitaTone.done.text)
            }
            ForEach(chore.ticks) { tick in
                Text("Erledigt von \(tick.name == "Du" ? "dir" : tick.name) um \(tick.at.formatted(date: .omitted, time: .shortened))")
                    .font(.footnote)
                    .foregroundStyle(VitaPalette.quietText)
            }
        } action: {
            WatchDetailCheckButton(title: button.title, isDone: button.isUndo, tone: .tasks, isDisabled: !button.isEnabled) {
                store.lists.complete(chore)
                dismiss()
            }
        }
        .navigationTitle("Aufgabe")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Ein Haken unter „Erledigt heute“ groß: wer, wann, Punkte. Den eigenen nimmt
/// der Knopf nach der Rückfrage zurück; die Ansicht zeigt dann das Warten.
private struct TickDetail: View {
    @Environment(WatchWeightStore.self) private var store
    let chore: ShownChore
    let tick: WatchChoreTick

    private var button: WatchChoreDetailButton {
        .forTick(tick, isUndoing: store.lists.isUndoing(tick))
    }

    var body: some View {
        WatchDetailPage {
            WatchDetailTitle(title: chore.item.title)
            Text("Erledigt von \(tick.name == "Du" ? "dir" : tick.name) um \(tick.at.formatted(date: .omitted, time: .shortened))")
                .font(.footnote)
                .foregroundStyle(VitaPalette.quietText)
            Text(tick.points == 1 ? "1 Punkt" : "\(tick.points) Punkte")
                .font(.title3.bold())
                .foregroundStyle(VitaTone.tasks.text)
        } action: {
            // Geht es grundsätzlich nicht, steht nur der Grund da statt eines gesperrten Knopfs.
            if let reason = button.reason {
                Text(reason)
                    .font(.footnote)
                    .foregroundStyle(VitaPalette.quietText)
            } else {
                WatchDetailCheckButton(title: button.title, isDone: button.isUndo, tone: .tasks, isDisabled: !button.isEnabled) {
                    store.lists.askUndo(tick, of: chore)
                }
            }
        }
        .navigationTitle("Haken")
        .navigationBarTitleDisplayMode(.inline)
    }
}
