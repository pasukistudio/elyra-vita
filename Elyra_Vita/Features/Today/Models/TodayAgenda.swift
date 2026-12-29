import Foundation

// MARK: - TodayAgenda

/// Was die Heute-Seite für einen Tag an Gewohnheiten und Aufgaben zeigt.
/// Reine Logik, damit sie ohne Oberfläche testbar ist.
enum TodayAgenda {
    /// Gewohnheiten, die am Tag fällig sind, sortiert nach Uhrzeit. Am Tag bereits
    /// abgehakte bleiben stehen (durchgestrichen), auch wenn sie danach nicht
    /// mehr fällig wären (z. B. „1× pro Woche“). Archivierte fallen weg.
    static func dueHabits(
        _ habits: [Habit],
        completions: [HabitCompletion],
        on date: Date,
        calendar: Calendar = .current
    ) -> [Habit] {
        // Einmal gruppieren statt für jede Gewohnheit über alle Abschlüsse.
        let daysByHabit = Dictionary(grouping: completions, by: \.habitID)
            .mapValues { $0.map { $0.calendarDay(in: calendar) } }
        return habits.filter { habit in
            guard !habit.isArchived else { return false }
            let days = daysByHabit[habit.id] ?? []
            let doneToday = days.contains { calendar.isDate($0, inSameDayAs: date) }
            return doneToday || habit.isDue(on: date, calendar: calendar, completionDays: days)
        }
        .sorted { $0.isBeforeByTime($1, on: date, calendar: calendar) }
    }

    /// Gewohnheiten, die für den Tagesfortschritt zählen: nur die an diesem Tag
    /// fälligen. Wochen- und Monatsziele sind keine Tagesaufgaben und zählen
    /// nicht mit. Heute und der Tab Gewohnheiten verwenden dieselbe Zählung.
    static func progressHabits(
        _ habits: [Habit],
        completions: [HabitCompletion],
        on date: Date,
        calendar: Calendar = .current
    ) -> [Habit] {
        dueHabits(habits, completions: completions, on: date, calendar: calendar)
            .filter { $0.recurrence != .weekly && $0.recurrence != .monthly }
    }

    /// An dem Tag noch offene Gewohnheiten, die für den Tag zählen (ohne Wochen-
    /// und Monatsziele).
    static func openHabits(
        _ habits: [Habit],
        completions: [HabitCompletion],
        on date: Date,
        calendar: Calendar = .current
    ) -> [Habit] {
        let done = Set(completions.filter { $0.isOn(date, calendar: calendar) }.map(\.habitID))
        return progressHabits(habits, completions: completions, on: date, calendar: calendar)
            .filter { !done.contains($0.id) }
    }

    /// Aufgaben aller aktiven Listen, die bis zum Ende des Tages fällig sind und
    /// noch offen sind (überfällige eingeschlossen). Am Tag erledigte bleiben
    /// durchgestrichen stehen, damit das Abhaken nicht sofort alles verschiebt.
    /// Reihenfolge: offene zuerst nach Fälligkeit, dann erledigte.
    static func dueTasks(
        _ tasks: [TodoTask],
        lists: [TodoList],
        on date: Date,
        calendar: Calendar = .current
    ) -> [TodoTask] {
        let activeLists = Set(lists.filter { !$0.isArchived }.map(\.id))
        // Einmalige mit Punkten haben ein Datum, gehören aber zu den Aufgaben mit
        // Punkten (`dueChores`) und werden über den Server abgehakt.
        let pointLists = Set(lists.filter(\.countsPoints).map(\.id))
        let dayStart = calendar.startOfDay(for: date)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return [] }

        let relevant = tasks.filter { task in
            guard activeLists.contains(task.listID), let due = task.dueDate, due < dayEnd else { return false }
            if task.hasPointsPlan, pointLists.contains(task.listID) { return false }
            if task.isCompleted {
                guard let completedAt = task.completedAt else { return false }
                return calendar.isDate(completedAt, inSameDayAs: date)
            }
            return true
        }
        let open = relevant.filter { !$0.isCompleted }.sorted(by: TodoTask.isInOpenOrder)
        let done = relevant.filter(\.isCompleted).sorted {
            ($0.completedAt ?? .distantPast) < ($1.completedAt ?? .distantPast)
        }
        return open + done
    }

    /// Eine Aufgabe mit Punkten auf der Heute-Karte.
    struct Chore: Identifiable {
        let task: TodoTask
        let list: TodoList
        /// Heute schon abgehakt (die Zeile steht durchgestrichen da).
        let isDone: Bool

        var id: UUID { task.id }
    }

    /// Aufgaben mit Punkten, die heute dran sind (überfällige eingeschlossen),
    /// nach derselben Einteilung wie im Tab Aufgaben (`ChoreDayGroups.due`). Heute
    /// abgehakte bleiben durchgestrichen stehen; „Bei Bedarf“ ist nie dran und
    /// fehlt deshalb, auch abgehakt. Offene zuerst, dann erledigte.
    @MainActor
    static func dueChores(
        _ tasks: [TodoTask],
        lists: [TodoList],
        completions: [TaskCompletion],
        today: String = PlainDay.string(from: .now)
    ) -> [Chore] {
        var open: [Chore] = []
        var done: [Chore] = []
        let index = TaskCompletionIndex(completions)
        for list in lists where !list.isArchived && list.countsPoints {
            let chores = tasks
                .filter { $0.listID == list.id && $0.isChore(in: list) }
                .sorted(by: TodoTask.isInOpenOrder)
            guard !chores.isEmpty else { continue }
            let groups = ChoreDayGroups(chores, in: list, index: index, today: today)
            open += groups.due.map { Chore(task: $0, list: list, isDone: false) }
            done += groups.doneToday
                // Einmalige ohne Datum sind wie „Bei Bedarf“ nie dran.
                .filter { $0.recurrence != .onDemand && !($0.recurrence == .once && $0.dueDate == nil) }
                .map { Chore(task: $0, list: list, isDone: true) }
        }
        return open + done
    }

    /// Ob eine offene Aufgabe vor dem Tag fällig war.
    static func isOverdue(_ task: TodoTask, on date: Date, calendar: Calendar = .current) -> Bool {
        guard !task.isCompleted, let due = task.dueDate else { return false }
        return due < calendar.startOfDay(for: date)
    }

    // MARK: Kacheln der Gewohnheiten

    /// Kacheln in der beim Öffnen festgelegten Reihenfolge. Neu Dazugekommenes
    /// hängt hinten an, Weggefallenes fehlt.
    static func tiles(_ due: [Habit], order: [UUID], limit: Int?) -> [Habit] {
        let known = order.compactMap { id in due.first { $0.id == id } }
        let all = known + due.filter { !order.contains($0.id) }
        return limit.map { Array(all.prefix($0)) } ?? all
    }

    // MARK: Aufgaben-Karte

    /// Die Liste, deren Punkte auf Heute stehen: die im Tab gewählte, sonst die
    /// erste mit Punkten.
    static func pointsList(_ lists: [TodoList], selected: UUID?) -> TodoList? {
        lists.first { $0.id == selected && $0.countsPoints } ?? lists.first(where: \.countsPoints)
    }

    /// Die ersten drei, dazu ich, wenn ich weiter hinten stehe.
    nonisolated static func shortRanking(_ standings: [ChoreScoreboard.Standing], me: UUID?) -> [ChoreScoreboard.Standing] {
        let top = standings.prefix(3)
        guard let me, !top.contains(where: { $0.userID == me }),
              let mine = standings.first(where: { $0.userID == me }) else { return Array(top) }
        return Array(top) + [mine]
    }

    /// Eine Aufgabe der Karte, mit oder ohne Punkte.
    struct Item: Identifiable {
        let task: TodoTask
        /// Mit Punkten: Abhaken läuft über den Server.
        var isChore = false
        let isDone: Bool
        /// Vor dem gewählten Tag fällig und noch offen.
        var isOverdue = false

        var id: UUID { task.id }
    }

    /// Welche Aufgaben seit dem Öffnen auf der Karte stehen.
    struct ShownTasks: Equatable {
        var day: Date
        var ids: [UUID]
    }

    /// Offenes und Erledigtes eines Tages aus allen Listen.
    @MainActor
    struct Tasks {
        /// So viele Zeilen stehen heute höchstens auf der Karte.
        static let rowLimit = 3

        /// Überfälliges zuerst (das älteste oben), dann was am Tag dran ist.
        private(set) var open: [Item] = []
        private(set) var done: [Item] = []
        private let tasks: [TodoTask]
        private let completions: [TaskCompletion]
        private let pointLists: Set<UUID>
        let isToday: Bool

        /// Punkte gibt es nur für heute: Abhaken zählt immer für den heutigen Tag.
        init(_ tasks: [TodoTask], lists: [TodoList], completions: [TaskCompletion], on date: Date, isToday: Bool) {
            self.tasks = tasks
            self.completions = completions
            pointLists = Set(lists.filter(\.countsPoints).map(\.id))
            self.isToday = isToday
            var items: [Item] = []
            if isToday {
                let start = Calendar.current.startOfDay(for: date)
                items += TodayAgenda.dueChores(tasks, lists: lists, completions: completions).map { chore in
                    // Bei x-mal pro Woche oder Monat wird es knapp, aber nichts überfällig.
                    let due = chore.task.recurrence.isCount ? nil : chore.task.choreDueDate
                    return Item(
                        task: chore.task, isChore: true, isDone: chore.isDone,
                        isOverdue: !chore.isDone && due.map { $0 < start } ?? false
                    )
                }
            }
            items += TodayAgenda.dueTasks(tasks, lists: lists, on: date).map {
                Item(task: $0, isDone: $0.isCompleted, isOverdue: TodayAgenda.isOverdue($0, on: date))
            }
            done = items.filter(\.isDone)
            let waiting = items.filter { !$0.isDone }
            // Gleich alte behalten ihre Reihenfolge.
            let overdue = waiting.filter(\.isOverdue).enumerated().sorted { left, right in
                let days = [left, right].map { Calendar.current.startOfDay(for: $0.element.task.sortDate ?? date) }
                return days[0] == days[1] ? left.offset < right.offset : days[0] < days[1]
            }
            open = overdue.map(\.element) + waiting.filter { !$0.isOverdue }
        }

        /// Die Zeilen der Karte. Was seit dem Öffnen dasteht (`shown`), behält auch
        /// abgehakt seinen Platz; Offenes füllt nur freie Plätze auf. An anderen Tagen
        /// stehen alle da, auch die dort erledigten.
        func rows(shown: [UUID] = []) -> [Item] {
            let kept = shown.compactMap { id in
                open.first { $0.id == id } ?? done.first { $0.id == id } ?? doneOnAnotherDay(id)
            }
            let all = kept + (isToday ? open : open + done).filter { !shown.contains($0.id) }
            return isToday ? Array(all.prefix(Self.rowLimit)) : all
        }

        /// Der Haken zählt für einen anderen Tag: am früheren Tag heute abgehakt
        /// oder gestern von jemand anderem, und der Abgleich kam erst jetzt.
        private func doneOnAnotherDay(_ id: UUID) -> Item? {
            guard let task = tasks.first(where: { $0.id == id }),
                  task.isCompleted || task.isOnceDone(completions: completions) else { return nil }
            return Item(task: task, isChore: task.hasPointsPlan && pointLists.contains(task.listID), isDone: true)
        }

        /// Offenes, für das in `rows` kein Platz ist.
        func hidden(besides rows: [Item]) -> [Item] {
            let ids = Set(rows.map(\.id))
            return open.filter { !ids.contains($0.id) }
        }

        /// Zählt auch Erledigtes mit, das nur noch in `rows` steht.
        func title(rows: [Item] = []) -> String {
            let doneCount = Set((done + rows.filter(\.isDone)).map(\.id)).count
            return switch open.count {
            case 0 where doneCount == 0: isToday ? "Heute keine Aufgaben" : "Keine Aufgaben"
            case 0 where isToday: "Alle Aufgaben geschafft"
            case 0: doneCount == 1 ? "1 Aufgabe erledigt" : "\(doneCount) Aufgaben erledigt"
            case 1: "1 Aufgabe offen"
            default: "\(open.count) Aufgaben offen"
            }
        }

        /// „2 überfällig“, sonst nil. Steht zusätzlich zum Punktestand da.
        var overdueText: String? {
            let count = open.count(where: \.isOverdue)
            return count > 0 ? "\(count) überfällig" : nil
        }

        /// Die Liste, die ein Tipp zeigen soll: die gewählte, wenn dort etwas offen
        /// ist, sonst die erste mit Offenem, sonst die mit dem Punktestand.
        func listToOpen(_ lists: [UUID], selected: UUID?, pointsList: UUID?) -> UUID? {
            let openLists = Set(open.map(\.task.listID))
            if let selected, openLists.contains(selected) { return selected }
            return lists.first(where: openLists.contains) ?? pointsList
        }
    }
}
