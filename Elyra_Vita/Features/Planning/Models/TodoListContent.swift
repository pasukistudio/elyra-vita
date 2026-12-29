import SwiftData
import SwiftUI

// MARK: - TodoListContent

/// Was die Seite einer Aufgabenliste zeigt: die Gruppen Heute, Jederzeit und
/// Demnächst, Erledigtes und die Erledigungen je Aufgabe. Einmal je
/// Darstellung bauen.
@MainActor
struct TodoListContent {
    let list: TodoList
    /// Offen in Listenreihenfolge. Wiederkehrende Aufgaben mit Punkten bleiben
    /// immer offen; ihr Haken gilt nur der aktuellen Runde. Einmalige stehen
    /// am Tag des Hakens noch hier (unter „Erledigt“).
    let open: [TodoTask]
    /// Erledigte ohne Punkte und erledigte einmalige (nach dem Tag des Hakens),
    /// in der Reihenfolge von `tasks`.
    let completed: [TodoTask]
    /// Erledigungen nach Aufgabe.
    let index: TaskCompletionIndex
    let groups: ChoreDayGroups
    private let grouped: [TodoGroup: [TodoTask]]
    private let today: String

    /// `tasks`: die Aufgaben dieser Liste.
    init(
        list: TodoList, tasks: [TodoTask], completions: [TaskCompletion],
        today: String = PlainDay.string(from: .now)
    ) {
        self.init(list: list, tasks: tasks, index: TaskCompletionIndex(completions), today: today)
    }

    /// Mit schon gruppierten Erledigungen, wenn mehrere Listen gezählt werden.
    init(
        list: TodoList, tasks: [TodoTask], index: TaskCompletionIndex,
        today: String = PlainDay.string(from: .now)
    ) {
        self.list = list
        self.today = today
        let isFinished = { (task: TodoTask) -> Bool in
            guard task.isChore(in: list) else { return task.isCompleted }
            return TodoListContent.isFinishedOnce(task, completions: index[task.id], today: today)
        }
        open = tasks.filter { !isFinished($0) }.sorted(by: TodoTask.isInOpenOrder)
        completed = tasks.filter(isFinished)
        self.index = index
        groups = ChoreDayGroups(open, in: list, index: index, today: today)
        grouped = Self.grouped(open, groups: groups, index: index, today: today)
    }

    /// Heute: fällig oder liegen geblieben. Jederzeit: geht an jedem Tag, also
    /// x-mal pro Woche oder Monat, einmalig ohne Datum, bei Bedarf und alles
    /// ohne Datum. Demnächst: kommende Runden, spätere Daten und zuletzt, was im
    /// Zeitraum schon geschafft ist. Heute abgehakte stehen bei „Erledigt“.
    private static func grouped(
        _ open: [TodoTask], groups: ChoreDayGroups, index: TaskCompletionIndex, today: String
    ) -> [TodoGroup: [TodoTask]] {
        func waits(_ task: TodoTask) -> Bool {
            task.count(completions: index[task.id], today: today).map { $0.isComplete || !$0.canCompleteToday } ?? false
        }
        let counted = groups.thisWeek + groups.thisMonth
        let dueDays = Dictionary(uniqueKeysWithValues: groups.other.map { task in
            (task.id, task.dueDate.map { PlainDay.string(from: $0) })
        })
        let today = Set(groups.due.map(\.id) + groups.other.filter { dueDays[$0.id]?.map { $0 <= today } ?? false }.map(\.id))
        let undated = groups.other.filter { $0.dueDate == nil }
        let upcoming = Set(groups.later.map(\.id) + groups.other.map(\.id)).subtracting(today).subtracting(undated.map(\.id))
        return [
            .today: open.filter { today.contains($0.id) },
            .anytime: counted.filter { !waits($0) } + groups.once + groups.onDemand + undated,
            .upcoming: open.filter { upcoming.contains($0.id) } + counted.filter(waits),
        ]
    }

    func tasks(in group: TodoGroup) -> [TodoTask] {
        grouped[group] ?? []
    }

    /// Die Gruppen, die zu sehen sind: „Heute“ immer, wenn die Liste Punkte zählt
    /// oder nichts offen ist, sonst nur mit Inhalt. Die erste trägt „Neue Aufgabe“.
    var visibleGroups: [TodoGroup] {
        let filled = TodoGroup.allCases.filter { !tasks(in: $0).isEmpty }
        guard list.countsPoints || filled.isEmpty, filled.first != .today else { return filled }
        return [.today] + filled
    }

    /// Eine einmalige Aufgabe mit Punkten, die erledigt ist und nicht heute
    /// abgehakt wurde: Sie gehört zu den erledigten, nicht mehr zu den offenen.
    static func isFinishedOnce(_ task: TodoTask, completions: [TaskCompletion], today: String) -> Bool {
        guard task.isOnceDone(completions: completions) else { return false }
        return !completions.contains { $0.taskID == task.id && !$0.isSkipped && $0.doneOn == today && $0.dueOn == task.nextDue }
    }

    /// Die Haken von heute bei Aufgaben mit Punkten, je Haken eine Zeile.
    var ticks: [ChoreTick] {
        groups.ticks(index: index, me: ChoreNames.me, today: today)
    }

    /// Sonst heute Erledigtes, neueste zuerst.
    var completedToday: [TodoTask] {
        completedByDate.filter { PlainDay.string(from: completedDate($0)) == today }
    }

    /// An früheren Tagen Erledigtes, neueste zuerst.
    var completedEarlier: [TodoTask] {
        completedByDate.filter { PlainDay.string(from: completedDate($0)) != today }
    }

    private var completedByDate: [TodoTask] {
        completed.sorted { completedDate($0) > completedDate($1) }
    }

    /// Einmalige mit Punkten hakt der Server ab; dort zählt der Haken.
    private func completedDate(_ task: TodoTask) -> Date {
        task.completedAt ?? index[task.id].filter { !$0.isSkipped }.map(\.createdAt).max() ?? .distantPast
    }

    /// Was heute noch an Punkten zu holen ist.
    var openPointsToday: Int {
        groups.due.reduce(0) { $0 + $1.points }
    }

    /// Zustand einer Zeile mit Punkten; `nil` für gewöhnliche Aufgaben.
    func chore(
        for task: TodoTask, working: Set<UUID>, tick: TaskCompletion? = nil
    ) -> ChoreRowState? {
        guard task.isChore(in: list) else { return nil }
        return ChoreRowState.make(
            for: task, completions: index[task.id], me: ChoreNames.me, isWorking: working.contains(task.id),
            skipping: SyncCoordinator.shared.skippingAvailable, tick: tick
        )
    }
}

// MARK: - TodoGroup

/// Die Gruppen offener Aufgaben auf der Seite „Aufgaben“.
enum TodoGroup: CaseIterable, Identifiable {
    case today, anytime, upcoming

    var id: Self { self }

    var title: String {
        switch self {
        case .today: "Heute"
        case .anytime: "Jederzeit"
        case .upcoming: "Demnächst"
        }
    }
}

// MARK: - TodoListEditing

/// Ändern einer Aufgabenliste.
@MainActor
enum TodoListEditing {
    /// Neue Aufgabe ans Ende der Liste. `true`, wenn gespeichert.
    static func add(title: String, to list: TodoList, tasks: [TodoTask], in context: ModelContext) -> Bool {
        let next = (tasks.map(\.sortOrder).max() ?? -1) + 1
        context.insert(TodoTask(listID: list.id, title: title, sortOrder: next))
        list.updatedAt = .now
        return PersistenceErrorReporter.save(context, operation: "To-do hinzufügen")
    }

    /// Haken setzen oder zurücknehmen. Aufgaben mit Punkten gehen über den Server.
    static func toggle(
        _ task: TodoTask, chore: ChoreRowState?, in list: TodoList, actions: ChoreActions,
        context: ModelContext, askUndo: (TaskCompletion) -> Void
    ) {
        if let chore {
            ChoreToggle.run(task: task, state: chore, actions: actions, context: context, askUndo: askUndo)
            return
        }
        task.update(isCompleted: !task.isCompleted)
        list.updatedAt = .now
        PersistenceErrorReporter.save(context, operation: "To-do aktualisieren")
    }

    /// Hinweis mit „Rückgängig“ nach dem Abhaken einer Aufgabe ohne Punkte.
    static func offerUndo(of task: TodoTask, in list: TodoList, context: ModelContext) {
        guard task.isCompleted else { return VitaUndoToast.shared.hide() }
        VitaUndoToast.shared.show("„\(task.title)“ erledigt", systemImage: "checkmark.circle.fill") {
            guard task.modelContext != nil, !task.isDeleted, task.isCompleted else { return }
            toggle(task, chore: nil, in: list, actions: ChoreActions(), context: context) { _ in }
        }
    }

    /// Neue Reihenfolge nach dem Ziehen; `rows` in der gezeigten Reihenfolge.
    static func move(
        _ rows: [TodoTask], from source: IndexSet, to destination: Int, in list: TodoList, context: ModelContext
    ) {
        var reordered = rows
        reordered.move(fromOffsets: source, toOffset: destination)
        for (index, task) in reordered.enumerated() {
            task.sortOrder = index
            task.updatedAt = .now
        }
        list.updatedAt = .now
        PersistenceErrorReporter.save(context, operation: "To-do sortieren")
    }
}
