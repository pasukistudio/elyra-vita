import SwiftData
import SwiftUI

// MARK: - Karten der Heute-Seite: Gewohnheiten und Aufgaben

extension OverviewView {
    private var isToday: Bool { Calendar.current.isDateInToday(selectedDate) }

    // MARK: Gewohnheiten

    /// Kacheln der am gewählten Tag fälligen Gewohnheiten, Offenes zuerst. Heute
    /// höchstens vier, der Rest steht im Tab. An anderen Tagen alle: Nur hier
    /// lässt sich ein früherer Tag nachtragen.
    @ViewBuilder
    var habitsCard: some View {
        let due = TodayAgenda.dueHabits(habits, completions: habitCompletions, on: selectedDate)
        if !due.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                habitsHeader(detail: habitsDetail)
                habitTiles(TodayAgenda.tiles(due, order: habitOrder, limit: isToday ? 4 : nil))
            }
            .vitaCard()
        } else if isToday {
            VStack(alignment: .leading, spacing: VitaSpacing.xSmall) {
                if habits.contains(where: { !$0.isArchived }) {
                    habitsHeader(detail: "Heute nichts dran").padding(.bottom, -10)
                } else {
                    Text("Gewohnheiten").font(.vitaCardTitle)
                    VitaEmptyRow(
                        message: "Noch keine Gewohnheiten", actionTitle: "Neue Gewohnheit", tone: .habits,
                        action: unlessSwiping(onNewHabit)
                    )
                }
            }
            .vitaCard()
        }
    }

    /// Wochen- und Monatsziele zählen nicht für den Tag, wie im Tab Gewohnheiten.
    private var habitsDetail: String? {
        let counted = TodayAgenda.progressHabits(habits, completions: habitCompletions, on: selectedDate)
        guard !counted.isEmpty else { return nil }
        let open = counted.count { !isDone($0) }
        return open == 0 ? "Alles geschafft" : "\(open) offen"
    }

    /// Legt die Reihenfolge der Kacheln fest. Nur beim Öffnen und beim
    /// Tageswechsel, damit beim Abhaken nichts unter dem Finger wegspringt.
    func sortHabits() {
        let due = TodayAgenda.dueHabits(habits, completions: habitCompletions, on: selectedDate)
        habitOrder = (due.filter { !isDone($0) } + due.filter(isDone)).map(\.id)
    }

    /// Der Tab zeigt den heutigen Tag, deshalb führt nur heute ein Pfeil dorthin.
    @ViewBuilder
    private func habitsHeader(detail: String?) -> some View {
        if isToday {
            Button(action: unlessSwiping(onOpenHabits)) {
                HStack(spacing: VitaSpacing.small) {
                    VitaSectionHeader(title: "Gewohnheiten", detail: detail)
                    VitaChevron()
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, -10)
            .accessibilityHint("Zeigt alle Gewohnheiten")
            .accessibilityIdentifier("overview.habits")
        } else {
            VitaSectionHeader(title: "Gewohnheiten", detail: detail)
                .padding(.bottom, VitaSpacing.small)
        }
    }

    private func habitTiles(_ tiles: [Habit]) -> some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let column = GridItem(.flexible(), spacing: VitaSpacing.xSmall, alignment: .top)
        return LazyVGrid(columns: Array(repeating: column, count: isLarge ? 2 : 4), spacing: 14) {
            ForEach(tiles) { habit in
                habitTile(habit, isLarge: isLarge)
            }
        }
    }

    private func habitTile(_ habit: Habit, isLarge: Bool) -> some View {
        let done = isDone(habit)
        let health = healthDetail(habit)
        let time = habit.reminderTimeOrNil(on: selectedDate)
        return Button(action: unlessSwiping { toggle(habit) }) {
            VStack(spacing: 7) {
                VitaSymbolField(
                    systemImage: habit.displaySymbol, color: habit.displayColor, mark: done ? .done : .open, size: 46
                )
                VStack(spacing: 1) {
                    Text(habit.name)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(done ? VitaPalette.quietText : .primary)
                        .lineLimit(isLarge ? nil : 2)
                        .minimumScaleFactor(isLarge ? 1 : 0.8)
                    // Was noch fehlt, laut Health. Die Uhrzeit steht im Tab Gewohnheiten.
                    if !done, let health {
                        Text(health)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(VitaPalette.quietText)
                            .lineLimit(isLarge ? nil : 2)
                            .minimumScaleFactor(0.8)
                    }
                }
                .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(trigger: done) { _, new in new ? .success : .impact(weight: .light) }
        .accessibilityLabel(habit.name)
        .accessibilityValue(
            [done ? "Erledigt" : "Offen", time, health.map { "Apple Health: \($0)" }]
                .compactMap(\.self)
                .joined(separator: ", ")
        )
    }

    /// Stand der Health-Automatik, nur für heute und nur mit gelesenem Wert.
    private func healthDetail(_ habit: Habit) -> String? {
        guard habit.hasHealthAutomation, let metric = habit.autoMetric else { return nil }
        if isDone(habit), habit.isAutoChecked(on: selectedDate) {
            return HabitAutoCheckService.shared.progressText(for: habit, on: selectedDate)
                .map { "Automatisch · \($0)" } ?? "Automatisch abgehakt"
        }
        return HabitAutoCheckService.shared.progressText(for: habit, on: selectedDate)
            ?? "Ziel: \(metric.targetText(habit.autoTarget))"
    }

    private func isDone(_ habit: Habit) -> Bool {
        HabitDayToggle.isDone(habit, on: selectedDate, completions: habitCompletions)
    }

    private func toggle(_ habit: Habit) {
        let message = BookingDayTitle.title("„\(habit.name)“ geschafft", for: selectedDate)
        HabitEditing.toggle(habit, on: selectedDate, message: message, in: modelContext)
    }

    // MARK: Aufgaben

    private var activeLists: [TodoList] {
        TodoListLayout.ordered(
            todoLists.filter { !$0.isArchived }, order: TodoListLayout.decode(storedListOrder), id: \.id
        )
    }

    private func tasksAgenda(_ lists: [TodoList]) -> TodayAgenda.Tasks {
        TodayAgenda.Tasks(todoTasks, lists: lists, completions: taskCompletions, on: selectedDate, isToday: isToday)
    }

    /// Legt die Zeilen der Aufgaben neu fest. Nur beim Öffnen und beim
    /// Tageswechsel, damit beim Abhaken nichts nachrückt.
    func sortTasks() {
        shownTasks = .init(day: selectedDay, ids: tasksAgenda(activeLists).rows().map(\.id))
    }

    /// Wie viel am gewählten Tag offen ist, wie es um die Punkte steht und bis zu
    /// drei fällige Aufgaben zum Abhaken, an anderen Tagen alle. Ein Tipp auf den
    /// Kopf öffnet die passende Liste. Ohne Listen bleibt die Karte weg.
    @ViewBuilder
    var tasksCard: some View {
        let lists = activeLists
        if !lists.isEmpty {
            let agenda = tasksAgenda(lists)
            let rows = agenda.rows(shown: shownTasks?.day == selectedDay ? shownTasks?.ids ?? [] : [])
            let selected = UUID(uuidString: storedList)
            let pointsList = isToday ? TodayAgenda.pointsList(lists, selected: selected) : nil
            VStack(alignment: .leading, spacing: VitaSpacing.small) {
                Button(action: unlessSwiping {
                    onOpenTasks(agenda.listToOpen(lists.map(\.id), selected: selected, pointsList: pointsList?.id))
                }) {
                    TodayTasksLabel(
                        title: agenda.title(rows: rows), overdue: agenda.overdueText, list: pointsList,
                        completions: taskCompletions
                    )
                    .modifier(HeldHeight(isHeld: rows.contains(where: \.isDone)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Zeigt die Aufgaben")
                .accessibilityIdentifier("overview.tasks")
                ForEach(rows) { item in
                    Divider()
                    taskRow(item, lists: lists) {
                        // Auch später Dazugekommenes (Abgleich) behält so seinen Platz.
                        shownTasks = .init(day: selectedDay, ids: rows.map(\.id))
                    }
                }
                moreTasks(agenda.hidden(besides: rows))
            }
            // Gemerkte Höhen gelten nur für den Tag.
            .id(selectedDay)
            .vitaCard()
            // Namen und Personen für den Punktestand.
            .task(id: pointsList?.id) {
                guard pointsList != nil, HouseholdService.shared.households.isEmpty else { return }
                await HouseholdService.shared.load()
            }
        }
    }

    /// Führt zur Liste der ersten Aufgabe, die hier keinen Platz hat.
    @ViewBuilder
    private func moreTasks(_ hidden: [TodayAgenda.Item]) -> some View {
        if let first = hidden.first {
            Divider()
            Button(action: unlessSwiping { onOpenTasks(first.task.listID) }) {
                HStack(spacing: VitaSpacing.small) {
                    Text(hidden.count == 1 ? "1 weitere Aufgabe" : "\(hidden.count) weitere Aufgaben")
                        .font(.subheadline.weight(.medium))
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    VitaChevron()
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.bottom, -VitaSpacing.small)
            .accessibilityHint("Zeigt die Aufgaben")
            .accessibilityIdentifier("overview.tasks.more")
        }
    }

    @ViewBuilder
    private func taskRow(
        _ item: TodayAgenda.Item, lists: [TodoList], willToggle: @escaping () -> Void
    ) -> some View {
        if let list = lists.first(where: { $0.id == item.task.listID }) {
            let chore = item.isChore ? ChoreRowState.make(
                for: item.task, completions: taskCompletions, me: ChoreNames.me,
                isWorking: choreActions.working.contains(item.id)
            ) : nil
            TodayTaskRow(item: item, chore: chore, listName: lists.count > 1 ? list.name : nil) {
                guard !lastDaySwipe.isRecent else { return }
                willToggle()
                withAnimation(.snappy) {
                    TodoListEditing.toggle(
                        item.task, chore: chore, in: list, actions: choreActions, context: modelContext
                    ) { pendingChoreUndo = $0 }
                }
                // Aufgaben mit Punkten melden sich selbst (`ChoreUndoToast`).
                guard chore == nil else { return }
                TodoListEditing.offerUndo(of: item.task, in: list, context: modelContext)
            }
        }
    }
}

// MARK: - HeldHeight

/// Hält nach dem Abhaken mindestens die Höhe von vorher, damit darunter nichts
/// hochrückt, wenn Text wegfällt.
private struct HeldHeight: ViewModifier {
    let isHeld: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var height: CGFloat?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
                if !isHeld { height = new }
            }
            .frame(minHeight: isHeld ? height : nil)
            .onChange(of: dynamicTypeSize) { height = nil }
    }
}

// MARK: - TodayTaskRow

/// Eine fällige Aufgabe zum Abhaken, wie auf der Seite „Aufgaben“, aber knapper:
/// darunter nur, was wartet oder wer sie erledigt hat, und bei mehreren die Liste.
private struct TodayTaskRow: View {
    let item: TodayAgenda.Item
    /// Gesetzt bei Aufgaben mit Punkten.
    let chore: ChoreRowState?
    let listName: String?
    let onToggle: () -> Void

    var body: some View {
        let status = TodoTaskStatus(task: item.task, chore: chore)
        let (text, spoken) = texts(status)
        VitaCheckRow(
            title: item.task.title,
            systemImage: item.task.displaySymbol,
            tone: .tasks,
            symbolColor: item.task.displayColor,
            isDone: item.isDone,
            isWorking: chore?.isWorking == true,
            spokenDetails: [
                spoken, listName,
                chore.map { ChorePointsLabel.spoken(item.task, chore: $0) },
            ].compactMap(\.self).joined(separator: ", "),
            hint: item.isDone && chore?.undoable != nil ? "Bietet das Zurücknehmen an" : "",
            onToggle: onToggle
        ) {
            let line = HStack(alignment: .firstTextBaseline, spacing: 4) {
                details(text, isWaiting: status.isWaiting, separator: "· ")
            }
            ViewThatFits(in: .horizontal) {
                line
                if item.isDone, chore != nil, let text {
                    // Wer es war, darf die Zeile nicht höher machen als vorher:
                    // Dann fehlt eher die Liste.
                    Text(text).foregroundStyle(VitaPalette.quietText).lineLimit(1)
                } else {
                    // Was nicht nebeneinander passt, steht untereinander.
                    VStack(alignment: .leading, spacing: 2) {
                        details(text, isWaiting: status.isWaiting)
                    }
                }
            }
            .font(.subheadline)
            .monospacedDigit()
        } trailing: {
            if let chore { ChorePointsLabel(task: item.task, chore: chore) }
        }
        .modifier(HeldHeight(isHeld: item.isDone))
    }

    /// Text unter dem Namen und dasselbe für VoiceOver.
    private func texts(_ status: TodoTaskStatus) -> (String?, String?) {
        guard let chore else { return item.isOverdue ? (status.text, status.spoken) : (nil, nil) }
        if status.isWaiting || chore.doneToday != nil { return (status.text, status.spoken) }
        if item.isDone { return (status.last, status.last) }
        // Ohne Listenname steht hier der Plan, wie auf der Seite „Aufgaben“: So
        // ist nach dem Abhaken schon Platz dafür, wer es war.
        return listName == nil ? (status.text ?? "Heute", status.spoken ?? "Heute") : (nil, nil)
    }

    @ViewBuilder
    private func details(_ text: String?, isWaiting: Bool, separator: String = "") -> some View {
        if let text {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if isWaiting {
                    Image(systemName: "clock.fill").font(.footnote)
                }
                Text(text).fontWeight(isWaiting ? .semibold : .regular)
            }
            .foregroundStyle(isWaiting ? VitaTone.amber.text : VitaPalette.quietText)
        }
        if let listName {
            Text((text == nil ? "" : separator) + listName)
                .foregroundStyle(VitaPalette.quietText)
        }
    }
}

// MARK: - TodayTasksLabel

/// Kopf der Aufgaben-Karte: offene Aufgaben und wer im Monat führt. Zu zweit
/// steht der Punktestand daneben, ab drei Personen als kurze Rangliste darunter.
private struct TodayTasksLabel: View {
    let title: String
    /// „2 überfällig“, sonst nil.
    let overdue: String?
    /// Liste, deren Punkte gezeigt werden; nil ohne Punkte.
    let list: TodoList?
    let completions: [TaskCompletion]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let me = ChoreNames.me
        let members = list.map { ChoreScoreFormat.members(of: $0, completions: completions, me: me) } ?? []
        let month = list.map { list in
            ChoreScoreboard.month(
                ChoreScoreboard.monthKey(for: .now),
                completions: completions.filter { $0.listID == list.id },
                members: members
            )
        }
        let duel = month.flatMap { duel($0, me: me) }
        let isLarge = dynamicTypeSize.isAccessibilitySize
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: VitaSpacing.medium) {
                if !isLarge {
                    VitaSymbolField(systemImage: TodayCard.tasks.systemImage, tone: .tasks)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.vitaCardTitle)
                        .contentTransition(.numericText())
                    if let overdue {
                        Label(overdue, systemImage: "clock.fill")
                            .labelIconToTitleSpacing(VitaSpacing.xxSmall)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(VitaTone.amber.text)
                    }
                    // Zu zweit steht der Punktestand schon rechts, Überfälliges geht dann vor.
                    if let month, overdue == nil || duel == nil || isLarge {
                        Text(scoreText(month, me: me))
                            .font(.subheadline)
                            .foregroundStyle(VitaPalette.quietText)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if let duel, !isLarge { score(duel, me: me, members: members) }
                VitaChevron()
            }
            if let duel, isLarge {
                score(duel, me: me, members: members)
            } else if let month, month.standings.count > 2 {
                ranking(month, me: me, members: members)
            }
        }
    }

    /// Ich und die andere Person, wenn genau zwei mitspielen.
    private func duel(_ month: ChoreScoreboard.Month, me: UUID?) -> [ChoreScoreboard.Standing]? {
        guard month.standings.count == 2, let mine = month.standings.first(where: { $0.userID == me }),
              let other = month.standings.first(where: { $0.userID != me }) else { return nil }
        return [mine, other]
    }

    private func scoreText(_ month: ChoreScoreboard.Month, me: UUID?) -> String {
        guard month.standings.count == 1, let mine = month.standings.first, mine.userID == me, mine.points > 0 else {
            return ChoreScoreFormat.lead(month, me: me)
        }
        return "Du hast \(ChoreFormat.points(mine.points))"
    }

    /// Zwei Personen nebeneinander, die Punkte unter dem Kreis.
    private func score(_ duel: [ChoreScoreboard.Standing], me: UUID?, members: [UUID]) -> some View {
        HStack(spacing: VitaSpacing.medium) {
            ForEach(duel) { standing in
                let tone = VitaPersonColor.tone(for: standing.userID, me: me, members: members)
                VStack(spacing: 1) {
                    VitaPersonBadge(name: ChoreNames.name(for: standing.userID, me: me), tone: tone, size: 24)
                    points(standing, tone: tone)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ChoreScoreFormat.spoken(standing, me: me))
            }
        }
        .fixedSize()
    }

    private func ranking(_ month: ChoreScoreboard.Month, me: UUID?, members: [UUID]) -> some View {
        VStack(spacing: VitaSpacing.xSmall) {
            ForEach(TodayAgenda.shortRanking(month.standings, me: me)) { standing in
                let name = ChoreNames.name(for: standing.userID, me: me)
                let tone = VitaPersonColor.tone(for: standing.userID, me: me, members: members)
                HStack(spacing: VitaSpacing.small) {
                    VitaPersonBadge(name: name, tone: tone, size: 24)
                    Text(name).font(.subheadline)
                    Spacer(minLength: VitaSpacing.small)
                    points(standing, tone: tone)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ChoreScoreFormat.spoken(standing, me: me))
            }
        }
    }

    private func points(_ standing: ChoreScoreboard.Standing, tone: VitaTone?) -> some View {
        Text("\(standing.points)")
            .font(.subheadline.bold().monospacedDigit())
            .foregroundStyle(tone?.text ?? VitaPalette.quietText)
            .contentTransition(.numericText())
    }
}
