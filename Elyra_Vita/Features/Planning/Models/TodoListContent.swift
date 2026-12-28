import SwiftData
import SwiftUI

// MARK: - TodoListContent

/// Was der Abschnitt im Tab „Aufgaben“ und die Listenansicht gleich zeigen: offene
/// und erledigte Aufgaben, die Einteilung einer Punkte-Liste und die
/// Erledigungen je Aufgabe. Einmal je Darstellung bauen.
@MainActor
struct TodoListContent {
    let list: TodoList
    /// Offen in Listenreihenfolge. Wiederkehrende Aufgaben mit Punkten bleiben
    /// immer offen; ihr Haken gilt nur der aktuellen Runde. Einmalige stehen
    /// am Tag des Hakens noch hier (unter „Erledigt heute“).
    let open: [TodoTask]
    /// Erledigte ohne Punkte und erledigte einmalige (nach dem Tag des Hakens),
    /// in der Reihenfolge von `tasks`.
    let completed: [TodoTask]
    /// Erledigungen nach Aufgabe.
    let index: TaskCompletionIndex
    let groups: ChoreDayGroups

    /// `tasks`: die Aufgaben dieser Liste.
    init(list: TodoList, tasks: [TodoTask], completions: [TaskCompletion]) {
        self.list = list
        let index = TaskCompletionIndex(completions)
        let today = PlainDay.string(from: .now)
        let isFinished = { (task: TodoTask) -> Bool in
            guard task.isChore(in: list) else { return task.isCompleted }
            return TodoListContent.isFinishedOnce(task, completions: index[task.id], today: today)
        }
        open = tasks.filter { !isFinished($0) }.sorted(by: TodoTask.isInOpenOrder)
        completed = tasks.filter(isFinished)
        self.index = index
        groups = ChoreDayGroups(open, in: list, index: index, today: today)
    }

    /// Eine einmalige Aufgabe mit Punkten, die erledigt ist und nicht heute
    /// abgehakt wurde: Sie gehört zu den erledigten, nicht mehr zu den offenen.
    static func isFinishedOnce(_ task: TodoTask, completions: [TaskCompletion], today: String) -> Bool {
        guard task.isOnceDone(completions: completions) else { return false }
        return !completions.contains { $0.taskID == task.id && !$0.isSkipped && $0.doneOn == today && $0.dueOn == task.nextDue }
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
