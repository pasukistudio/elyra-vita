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
            VStack(alignment: .leading, spacing: VitaSpacing.xxSmall) {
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
                    // Was noch fehlt: der Stand aus Health, sonst die Uhrzeit.
                    if !done, let detail = health ?? time {
                        Text(detail)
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
        HabitDayToggle.toggle(habit, on: selectedDate, completions: habitCompletions, in: modelContext)
    }

    // MARK: Aufgaben

    /// Wie viel am gewählten Tag offen ist und wie es um die Punkte steht. Ein
    /// Tipp öffnet die passende Liste. Ohne Listen bleibt die Karte weg.
    @ViewBuilder
    var tasksCard: some View {
        let lists = TodoListLayout.ordered(
            todoLists.filter { !$0.isArchived }, order: TodoListLayout.decode(storedListOrder), id: \.id
        )
        if !lists.isEmpty {
            let agenda = TodayAgenda.Tasks(
                todoTasks, lists: lists, completions: taskCompletions, on: selectedDate, isToday: isToday
            )
            let selected = UUID(uuidString: storedList)
            let pointsList = isToday ? TodayAgenda.pointsList(lists, selected: selected) : nil
            Button {
                onOpenTasks(agenda.listToOpen(lists.map(\.id), selected: selected, pointsList: pointsList?.id))
            } label: {
                TodayTasksLabel(agenda: agenda, list: pointsList, completions: taskCompletions)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Zeigt die Aufgaben")
            .accessibilityIdentifier("overview.tasks")
            .vitaCard()
            // Namen und Personen für den Punktestand.
            .task(id: pointsList?.id) {
                guard pointsList != nil, HouseholdService.shared.households.isEmpty else { return }
                await HouseholdService.shared.load()
            }
        }
    }
}

// MARK: - TodayTasksLabel

/// Inhalt der Aufgaben-Karte: offene Aufgaben und darunter, wer im Monat führt.
/// Zu zweit als Tauziehen, ab drei Personen als kurze Rangliste.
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
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: VitaSpacing.medium) {
                if !dynamicTypeSize.isAccessibilitySize {
                    VitaSymbolField(systemImage: TodayCard.tasks.systemImage, tone: .tasks)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(agenda.title)
                        .font(.vitaCardTitle)
                        .contentTransition(.numericText())
                    if let subtitle = month.map({ scoreText($0, me: me) }) ?? agenda.subtitle {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(VitaPalette.quietText)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                VitaChevron()
            }
            if let month {
                score(month, me: me, members: members)
            }
        }
    }

    private func scoreText(_ month: ChoreScoreboard.Month, me: UUID?) -> String {
        guard month.standings.count == 1, let mine = month.standings.first, mine.userID == me, mine.points > 0 else {
            return ChoreScoreFormat.lead(month, me: me)
        }
        return "Du hast \(ChoreFormat.points(mine.points))"
    }

    @ViewBuilder
    private func score(_ month: ChoreScoreboard.Month, me: UUID?, members: [UUID]) -> some View {
        if month.standings.count == 2, let mine = month.standings.first(where: { $0.userID == me }),
           let other = month.standings.first(where: { $0.userID != me }) {
            let tone = VitaPersonColor.tone(for: other.userID, me: me, members: members)
            HStack(spacing: VitaSpacing.small) {
                person(mine, tone: .petrol, me: me)
                VitaTugOfWar(
                    mine: mine.points, theirs: other.points, otherName: ChoreNames.name(for: other.userID, me: me),
                    otherTone: tone ?? .berry
                )
                // Wer führt, steht darüber als Text.
                .accessibilityHidden(true)
                person(other, tone: tone, isTrailing: true, me: me)
            }
        } else if month.standings.count > 2 {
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
    }

    private func person(
        _ standing: ChoreScoreboard.Standing, tone: VitaTone?, isTrailing: Bool = false, me: UUID?
    ) -> some View {
        HStack(spacing: VitaSpacing.xSmall) {
            if isTrailing { points(standing, tone: tone) }
            VitaPersonBadge(name: ChoreNames.name(for: standing.userID, me: me), tone: tone, size: 24)
            if !isTrailing { points(standing, tone: tone) }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ChoreScoreFormat.spoken(standing, me: me))
    }

    private func points(_ standing: ChoreScoreboard.Standing, tone: VitaTone?) -> some View {
        Text("\(standing.points)")
            .font(.subheadline.bold().monospacedDigit())
            .foregroundStyle(tone?.text ?? VitaPalette.quietText)
            .contentTransition(.numericText())
    }
}
