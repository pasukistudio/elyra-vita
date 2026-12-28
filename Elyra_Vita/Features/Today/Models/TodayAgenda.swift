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

    /// Offenes und Erledigtes eines Tages aus allen Listen.
    @MainActor
    struct Tasks {
        private(set) var openTitles: [String] = []
        private(set) var overdueCount = 0
        private(set) var doneCount = 0
        /// Listen, in denen etwas offen ist.
        private(set) var openLists: Set<UUID> = []
        let isToday: Bool

        /// Punkte gibt es nur für heute: Abhaken zählt immer für den heutigen Tag.
        init(_ tasks: [TodoTask], lists: [TodoList], completions: [TaskCompletion], on date: Date, isToday: Bool) {
            self.isToday = isToday
            if isToday {
                for chore in TodayAgenda.dueChores(tasks, lists: lists, completions: completions) {
                    add(chore.task, isDone: chore.isDone, isOverdue: false)
                }
            }
            for task in TodayAgenda.dueTasks(tasks, lists: lists, on: date) {
                add(task, isDone: task.isCompleted, isOverdue: TodayAgenda.isOverdue(task, on: date))
            }
        }

        private mutating func add(_ task: TodoTask, isDone: Bool, isOverdue: Bool) {
            if isDone {
                doneCount += 1
                return
            }
            openTitles.append(task.title)
            openLists.insert(task.listID)
            if isOverdue { overdueCount += 1 }
        }

        var title: String {
            switch openTitles.count {
            case 0 where doneCount == 0: isToday ? "Heute keine Aufgaben" : "Keine Aufgaben"
            case 0 where isToday: "Alle Aufgaben geschafft"
            case 0: doneCount == 1 ? "1 Aufgabe erledigt" : "\(doneCount) Aufgaben erledigt"
            case 1: "1 Aufgabe offen"
            default: "\(openTitles.count) Aufgaben offen"
            }
        }

        /// Ohne Punktestand: was ansteht.
        var subtitle: String? {
            guard !openTitles.isEmpty else { return nil }
            let names = openTitles.prefix(3).joined(separator: ", ")
            return overdueCount > 0 ? "\(overdueCount) überfällig: \(names)" : names
        }

        /// Die Liste, die ein Tipp zeigen soll: die gewählte, wenn dort etwas offen
        /// ist, sonst die erste mit Offenem, sonst die mit dem Punktestand.
        func listToOpen(_ lists: [UUID], selected: UUID?, pointsList: UUID?) -> UUID? {
            if let selected, openLists.contains(selected) { return selected }
            return lists.first(where: openLists.contains) ?? pointsList
        }
    }
}
