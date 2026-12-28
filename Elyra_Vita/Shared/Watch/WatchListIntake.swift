import Foundation
import OSLog
import SwiftData

/// Hakt Artikel und Aufgaben nach einer Nachricht der Uhr ab und liefert die
/// Listen für die Uhr.
@MainActor
enum WatchListIntake {
    private static let logger = Logger.vita("WatchList")

    /// Höchstzahlen, damit der Stand für die Übertragung klein bleibt.
    static let maxLists = 6
    static let maxOpenItems = 40
    static let maxDoneItems = 8
    static let maxChores = 20

    /// `true`, wenn der Eintrag existiert und der Zustand jetzt stimmt. Ist der
    /// Eintrag nach dem Tippen auf der Uhr anders geändert worden, gilt die
    /// neuere Änderung (`false`).
    @discardableResult
    static func apply(_ request: WatchListToggle, in context: ModelContext) -> Bool {
        let itemID = request.itemID
        switch request.kind {
        case .shopping:
            let items = (try? context.fetch(FetchDescriptor<ShoppingListItem>(predicate: #Predicate { $0.id == itemID }))) ?? []
            guard let item = items.first, !request.isOutdated(comparedTo: item.updatedAt) else { return false }
            if item.isCompleted != request.isDone { item.update(isCompleted: request.isDone) }
        case .todo:
            let tasks = (try? context.fetch(FetchDescriptor<TodoTask>(predicate: #Predicate { $0.id == itemID }))) ?? []
            guard let task = tasks.first else { return false }
            // Aufgaben mit Punkten hakt nur der Server ab (`WatchChoreRequest`).
            // Eine ältere Uhr schickt sie nie als gewöhnliche Aufgabe.
            let listID = task.listID
            let list = try? context.fetch(FetchDescriptor<TodoList>(predicate: #Predicate { $0.id == listID })).first
            guard !task.isChore(in: list), !request.isOutdated(comparedTo: task.updatedAt) else { return false }
            if task.isCompleted != request.isDone { task.update(isCompleted: request.isDone) }
        }
        do {
            try context.save()
            return true
        } catch {
            context.rollback()
            logger.error("Liste von der Uhr nicht gespeichert: \(error.localizedDescription)")
            return false
        }
    }

    static func state(in context: ModelContext, now: Date = .now, calendar: Calendar = .current) -> WatchListState {
        WatchListState(
            shopping: shoppingGroups(in: context),
            todos: todoGroups(in: context, today: PlainDay.string(from: now, calendar: calendar))
        )
    }

    private static func shoppingGroups(in context: ModelContext) -> [WatchListGroup] {
        let lists = (try? context.fetch(FetchDescriptor<ShoppingList>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        ))) ?? []
        let items = (try? context.fetch(FetchDescriptor<ShoppingListItem>())) ?? []
        return lists.filter { !$0.isArchived }.prefix(maxLists).map { list in
            let mine = items.filter { $0.listID == list.id }
            let open = mine.filter { !$0.isCompleted }.sorted(by: order)
            let done = mine.filter(\.isCompleted).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
            return WatchListGroup(
                id: list.id,
                name: list.name,
                items: open.prefix(maxOpenItems).map { watchItem($0, isDone: false) }
                    + done.prefix(maxDoneItems).map { watchItem($0, isDone: true) }
            )
        }
    }

    private static func order(_ a: ShoppingListItem, _ b: ShoppingListItem) -> Bool {
        a.sortOrder != b.sortOrder ? a.sortOrder < b.sortOrder : a.createdAt < b.createdAt
    }

    private static func watchItem(_ item: ShoppingListItem, isDone: Bool) -> WatchListItem {
        var detail: String?
        if item.quantity != 1 || (item.unit != "Stück" && !item.unit.isEmpty) {
            let amount = item.quantity.formatted(.number.precision(.fractionLength(0 ... 2)).locale(Locale(identifier: "de_DE")))
            detail = item.unit.isEmpty ? amount : "\(amount) \(item.unit)"
        }
        return WatchListItem(id: item.id, title: item.name, detail: detail, isDone: isDone)
    }

    private static func todoGroups(in context: ModelContext, today: String) -> [WatchListGroup] {
        // Eigene Reihenfolge aus dem Tab „Aufgaben“; Listen ohne Platz darin
        // (oder ganz ohne eigene Reihenfolge) wie bisher zuletzt geändert zuerst.
        let lists = TodoListLayout.ordered(
            (try? context.fetch(FetchDescriptor<TodoList>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))) ?? [],
            order: TodoListLayout.storedOrder(),
            id: \.id
        )
        let tasks = (try? context.fetch(FetchDescriptor<TodoTask>())) ?? []
        let completions = (try? context.fetch(FetchDescriptor<TaskCompletion>())) ?? []
        return lists.filter { !$0.isArchived }.prefix(maxLists).map { list in
            let mine = tasks.filter { $0.listID == list.id && !$0.isChore(in: list) }
            let open = mine.filter { !$0.isCompleted }.sorted {
                $0.sortOrder != $1.sortOrder ? $0.sortOrder < $1.sortOrder : $0.createdAt < $1.createdAt
            }
            let done = mine.filter(\.isCompleted).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
            func item(_ task: TodoTask, isDone: Bool) -> WatchListItem {
                let due = isDone ? nil : task.dueDate.map {
                    $0.formatted(.dateTime.day().month().locale(Locale(identifier: "de_DE")))
                }
                return WatchListItem(id: task.id, title: task.title, detail: due, isDone: isDone)
            }
            let chores = choreItems(
                tasks.filter { $0.listID == list.id && $0.isChore(in: list) },
                completions: completions,
                today: today
            )
            return WatchListGroup(
                id: list.id,
                name: list.name,
                items: open.prefix(maxOpenItems).map { item($0, isDone: false) }
                    + done.prefix(maxDoneItems).map { item($0, isDone: true) },
                chores: chores.isEmpty ? nil : chores
            )
        }
    }

    /// x-mal pro Woche/Monat für die Uhr. `nextDue` ist der Tag, ab dem es knapp
    /// wird (frühestens heute, nach einem Haken heute frühestens morgen): So
    /// rechnet auch eine Uhr, die die Anzahl nicht kennt, „Heute dran“ wie die
    /// App. Abgehakt heißt: Anzahl erreicht. Den Haken schickt die Uhr mit
    /// `nextDue`; der Server nimmt jeden Tag des Zeitraums an.
    static func countItem(_ task: TodoTask, count: ChoreCount, lastDoneOn: String? = nil) -> WatchChoreItem {
        let tomorrow = PlainDay.adding(1, to: count.today) ?? count.today
        let nextPeriod = PlainDay.adding(1, to: count.periodEnd) ?? count.periodEnd
        let soonest = count.doneToday ? tomorrow : count.today
        let nextDue = count.isComplete ? nextPeriod : max(count.tightFrom, soonest)
        let earliest = count.isComplete ? nextPeriod : max(soonest, count.planStart)
        return WatchChoreItem(
            id: task.id, title: task.title, nextDue: nextDue, earliest: earliest, points: task.points,
            isDone: count.isComplete, progress: count.text, period: task.recurrence == .perMonth ? "month" : "week",
            lastDoneOn: lastDoneOn
        )
    }

    /// Aufgaben mit Punkten: fällige und überfällige zuerst, dann nach Fälligkeit.
    /// Abgehakt heißt wie in der App: Für die aktuelle Fälligkeit gibt es eine
    /// Erledigung (bis der Abgleich die nächste Fälligkeit bringt).
    static func choreItems(_ tasks: [TodoTask], completions: [TaskCompletion], today: String) -> [WatchChoreItem] {
        choreItems(tasks, completions: completions, today: today, me: ChoreNames.me, now: .now)
    }

    /// `me`: das eigene Konto, für Namen und Zurücknehmen auf der Uhr.
    static func choreItems(
        _ tasks: [TodoTask], completions: [TaskCompletion], today: String, me: UUID?, now: Date
    ) -> [WatchChoreItem] {
        // Ausgelassene Runden kennt die Uhr nicht; sie zählen dort nicht als erledigt.
        // Einmal nach Aufgabe gruppiert, statt je Aufgabe mehrmals über alle.
        let index = TaskCompletionIndex(completions.filter { !$0.isSkipped })
        // Die Haken von heute, der neueste zuerst: unter „Erledigt heute“ auf der
        // Uhr, den eigenen kann sie zurücknehmen.
        func todayTicks(_ task: TodoTask) -> [WatchChoreTick] {
            index[task.id]
                .filter { $0.doneOn == today }
                .sorted { $0.createdAt > $1.createdAt }
                .map { completion in
                    WatchChoreTick(
                        id: completion.id, at: completion.createdAt,
                        name: ChoreNames.name(for: completion.userID, me: me), points: completion.points,
                        canUndo: TodoRecurrenceRules.canUndo(
                            userID: completion.userID, createdAt: completion.createdAt, me: me, now: now
                        )
                    )
                }
        }
        let items: [WatchChoreItem] = tasks.compactMap { task in
            let completions = index[task.id]
            // Wie in der App: Wer heute schon abgehakt hat, kann erst morgen wieder.
            let lastDoneOn = completions.map(\.doneOn).max()
            let shownDoneOn = lastDoneOn.flatMap { $0.isEmpty ? nil : $0 }
            if task.recurrence == .onDemand {
                // Bei Bedarf: jederzeit abhakbar.
                return WatchChoreItem(
                    id: task.id, title: task.title, nextDue: WatchChoreItem.onDemandDue, earliest: today,
                    points: task.points, isDone: false, lastDoneOn: shownDoneOn, onDemand: true,
                    lastDoneAt: completions.map(\.createdAt).max(),
                    todayTicks: todayTicks(task)
                )
            }
            if task.recurrence == .once {
                // Einmalig: jederzeit abhakbar, bis erledigt; erledigt nur am Tag des Hakens.
                guard let start = task.nextDue else { return nil }
                let done = task.isOnceDone(completions: completions)
                let doneToday = completions.contains { $0.doneOn == today && $0.dueOn == start }
                if done, !doneToday { return nil }
                return WatchChoreItem(
                    id: task.id, title: task.title, nextDue: task.onceDay() ?? WatchChoreItem.onDemandDue,
                    earliest: min(start, today), points: task.points, isDone: done, lastDoneOn: shownDoneOn,
                    todayTicks: todayTicks(task), once: true
                )
            }
            if let count = task.count(completions: completions, today: today) {
                var item = countItem(task, count: count, lastDoneOn: shownDoneOn)
                item.todayTicks = todayTicks(task)
                return item
            }
            guard let due = task.nextDue,
                  let earliest = TodoRecurrenceRules.earliestDay(
                      recurrence: task.recurrence, intervalDays: task.intervalDays, weekdays: task.weekdays,
                      nextDue: due, lastDoneOn: lastDoneOn
                  ) else { return nil }
            let done = completions.contains { $0.dueOn == due }
            return WatchChoreItem(
                id: task.id, title: task.title, nextDue: due, earliest: earliest, points: task.points, isDone: done,
                lastDoneOn: shownDoneOn, todayTicks: todayTicks(task)
            )
        }
        // Doppelte IDs (zum Beispiel nach einem Abgleich) dürfen hier nicht abstürzen.
        let order = Dictionary(tasks.map { ($0.id, ($0.sortOrder, $0.createdAt)) }, uniquingKeysWith: { first, _ in first })
        return Array(items.sorted { a, b in
            let aDue = !a.isDone && a.nextDue <= today
            let bDue = !b.isDone && b.nextDue <= today
            if aDue != bDue { return aDue }
            if a.isDone != b.isDone { return !a.isDone }
            if a.nextDue != b.nextDue { return a.nextDue < b.nextDue }
            let left = order[a.id], right = order[b.id]
            if left?.0 != right?.0 { return (left?.0 ?? 0) < (right?.0 ?? 0) }
            return (left?.1 ?? .distantPast) < (right?.1 ?? .distantPast)
        }.prefix(maxChores))
    }
}
