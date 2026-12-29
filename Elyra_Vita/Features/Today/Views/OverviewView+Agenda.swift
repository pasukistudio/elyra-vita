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
                        message: "Noch keine Gewohnheiten", actionTitle: "Neue Gewohnheit", tone: .habits, action: onNewHabit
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
            Button(action: onOpenHabits) {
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
        return Button { toggle(habit) } label: {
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

    /// Wie viel am gewählten Tag offen ist, wie es um die Punkte steht und bis
    /// zu drei Aufgaben zum Abhaken. Der Kopf öffnet die passende Liste. Ohne
    /// Listen bleibt die Karte weg.
    @ViewBuilder
    var tasksCard: some View {
        let lists = activeLists
        if !lists.isEmpty {
            let agenda = agenda(of: lists)
            let selected = UUID(uuidString: storedList)
            let pointsList = isToday ? TodayAgenda.pointsList(lists, selected: selected) : nil
            VStack(alignment: .leading, spacing: VitaSpacing.xSmall) {
                Button {
                    onOpenTasks(agenda.listToOpen(lists.map(\.id), selected: selected, pointsList: pointsList?.id))
                } label: {
                    TodayTasksLabel(agenda: agenda, list: pointsList, completions: taskCompletions)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Zeigt die Aufgaben")
                .accessibilityIdentifier("overview.tasks")
                ForEach(agenda.rows(order: taskOrder)) { entry in
                    Divider()
                    taskRow(entry, listName: lists.count > 1 ? entry.list.name : nil)
                }
            }
            .vitaCard()
            .choreAlerts(actions: choreActions, pendingUndo: $pendingChoreUndo)
            // Namen und Personen für den Punktestand.
            .task(id: pointsList?.id) {
                guard pointsList != nil, HouseholdService.shared.households.isEmpty else { return }
                await HouseholdService.shared.load()
            }
        }
    }

    private var activeLists: [TodoList] {
        TodoListLayout.ordered(
            todoLists.filter { !$0.isArchived }, order: TodoListLayout.decode(storedListOrder), id: \.id
        )
    }

    private func agenda(of lists: [TodoList]) -> TodayAgenda.Tasks {
        TodayAgenda.Tasks(
            todoTasks, lists: lists, completions: taskCompletions, on: selectedDate, isToday: isToday,
            working: choreActions.working
        )
    }

    /// Legt fest, welche Aufgaben zum Abhaken dastehen, wie `sortHabits`.
    func sortTasks() {
        taskOrder = agenda(of: activeLists).open.map(\.id)
    }

    private func taskRow(_ entry: TodayAgenda.Tasks.Entry, listName: String?) -> some View {
        let status = TodoTaskStatus(task: entry.task, chore: entry.chore)
        let points = entry.chore.map { ChoreFormat.points($0.doneToday?.points ?? entry.task.points) }
        // Von gestern liegen geblieben ist wichtiger als der Name der Liste.
        let detail = status.isWaiting && !entry.isDone ? status.text : listName
        return VitaCheckRow(
            title: entry.task.title,
            isDone: entry.isDone,
            isWorking: entry.chore?.isWorking == true,
            spokenDetails: [status.isWaiting ? status.spoken : nil, listName, points]
                .compactMap(\.self).joined(separator: ", ")
        ) {
            toggle(entry)
        } details: {
            if let detail {
                Text(detail)
                    .font(.subheadline.weight(status.isWaiting ? .semibold : .regular))
                    .foregroundStyle(status.isWaiting && !entry.isDone ? VitaTone.amber.text : VitaPalette.quietText)
            }
        } trailing: {
            if let points {
                Text(points)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(entry.isDone ? VitaPalette.quietText : VitaTone.tasks.text)
            }
        }
    }

    private func toggle(_ entry: TodayAgenda.Tasks.Entry) {
        let (task, list, context) = (entry.task, entry.list, modelContext)
        withAnimation(.snappy) {
            TodoListEditing.toggle(task, chore: entry.chore, in: list, actions: choreActions, context: context) {
                pendingChoreUndo = $0
            }
        }
        // Aufgaben mit Punkten melden sich selbst (`ChoreUndoToast`).
        guard entry.chore == nil else { return }
        TodoListEditing.offerUndo(of: task, in: list, context: context)
    }
}

// MARK: - TodayTasksLabel

/// Kopf der Aufgaben-Karte: offene Aufgaben und wer im Monat führt. Zu zweit
/// steht der Punktestand daneben, ab drei Personen als kurze Rangliste darunter.
private struct TodayTasksLabel: View {
    let agenda: TodayAgenda.Tasks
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
                    Text(agenda.title)
                        .font(.vitaCardTitle)
                        .contentTransition(.numericText())
                    if let overdue = agenda.overdueText {
                        Label(overdue, systemImage: "clock.fill")
                            .labelIconToTitleSpacing(VitaSpacing.xxSmall)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(VitaTone.amber.text)
                    }
                    // Zu zweit steht der Punktestand schon rechts, Überfälliges geht dann vor.
                    if let month, agenda.overdueText == nil || duel == nil || isLarge {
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
