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
    /// und Monatsziele). `keeping` lässt gerade Abgehakte stehen, damit man den
    /// Haken zurücknehmen kann.
    static func openHabits(
        _ habits: [Habit],
        completions: [HabitCompletion],
        on date: Date,
        keeping: Set<UUID> = [],
        calendar: Calendar = .current
    ) -> [Habit] {
        let done = Set(completions.filter { $0.isOn(date, calendar: calendar) }.map(\.habitID))
        return progressHabits(habits, completions: completions, on: date, calendar: calendar)
            .filter { keeping.contains($0.id) || !done.contains($0.id) }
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
}
