import SwiftData
import SwiftUI

// MARK: - TodoListContent

/// Was der Abschnitt auf „Planen“ und die Listenansicht gleich zeigen: offene
/// und erledigte Aufgaben, die Einteilung einer Punkte-Liste und die
/// Erledigungen je Aufgabe. Einmal je Darstellung bauen.
@MainActor
struct TodoListContent {
    let list: TodoList
    /// Offen in Listenreihenfolge. Aufgaben mit Punkten bleiben immer offen;
    /// ihr Haken gilt nur der aktuellen Runde.
    let open: [TodoTask]
    /// Erledigte ohne Punkte, in der Reihenfolge von `tasks`.
    let completed: [TodoTask]
    /// Erledigungen nach Aufgabe.
    let index: TaskCompletionIndex
    let groups: ChoreDayGroups

    /// `tasks`: die Aufgaben dieser Liste.
    init(list: TodoList, tasks: [TodoTask], completions: [TaskCompletion]) {
        self.list = list
        open = tasks.filter { !$0.isCompleted || $0.isChore(in: list) }.sorted(by: TodoTask.isInOpenOrder)
        completed = tasks.filter { $0.isCompleted && !$0.isChore(in: list) }
        index = TaskCompletionIndex(completions)
        groups = ChoreDayGroups(open, in: list, index: index)
    }

    /// Die Abschnitte, die zu sehen sind: „Heute dran“ immer, die anderen nur mit Inhalt.
    var visibleSections: [ChoreSection] {
        ChoreSection.allCases.filter { $0 == .due || !$0.tasks(in: groups).isEmpty }
    }

    /// Die Zeilen von „Erledigt heute“.
    var ticks: [ChoreTick] {
        groups.ticks(index: index, me: ChoreNames.me)
    }

    /// Zustand einer Zeile mit Punkten; `nil` für gewöhnliche Aufgaben.
    func chore(
        for task: TodoTask, working: Set<UUID>, section: ChoreSection? = nil, tick: TaskCompletion? = nil
    ) -> ChoreRowState? {
        guard task.isChore(in: list) else { return nil }
        return ChoreRowState.make(
            for: task, completions: index[task.id], me: ChoreNames.me, isWorking: working.contains(task.id),
            skipping: SyncCoordinator.shared.skippingAvailable, section: section, tick: tick
        )
    }
}

// MARK: - TodoListEditing

/// Ändern einer To-do-Liste, gleich für Abschnitt und Listenansicht.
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
}
