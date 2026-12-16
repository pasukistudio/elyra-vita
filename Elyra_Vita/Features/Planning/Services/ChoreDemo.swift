#if DEBUG
import Foundation
import SwiftData

/// Beispieldaten für Bildschirmfotos der Haushaltspunkte, ohne Konto und
/// Server. Nur mit leerem Speicher im Arbeitsspeicher (`--uitest-in-memory`)
/// und `--demo-household-points`; in Release-Builds gibt es das nicht.
@MainActor
enum ChoreDemo {
    static let launchArgument = "--demo-household-points"

    static func seedIfRequested(_ result: Result<ModelContainer, Error>) {
        guard AppModelContainer.usesInMemoryStore,
              ProcessInfo.processInfo.arguments.contains(launchArgument),
              case let .success(container) = result else { return }
        let context = container.mainContext
        let me = UUID(), anna = UUID(), ben = UUID(), household = UUID()
        ChoreNames.demoMe = me
        ChoreNames.demoNames = [anna: "Anna", ben: "Ben"]

        let today = PlainDay.string(from: .now)
        func day(_ offset: Int) -> String { PlainDay.adding(offset, to: today) ?? today }

        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        context.insert(list)

        func chore(_ title: String, _ recurrence: TodoRecurrence, weekday: Int? = nil, interval: Int = 1,
                   points: Int, due: String?, reminder: Int? = nil, order: Int) -> TodoTask {
            let task = TodoTask(listID: list.id, title: title, sortOrder: order)
            task.updateSchedule(recurrence: recurrence, weekday: weekday, intervalDays: interval, points: points,
                                reminderMinutes: reminder, today: today)
            if let due { task.nextDue = due }
            context.insert(task)
            return task
        }
        let saturday = chore("Wäsche waschen", .weekly, weekday: 6, points: 3, due: nil, reminder: 9 * 60, order: 0)
        let towels = chore("Handtücher wechseln", .interval, interval: 2, points: 1, due: day(-1), order: 1)
        let bath = chore("Bad putzen", .weekly, weekday: PlainDay.isoWeekday(of: today), points: 4, due: today, reminder: 18 * 60, order: 2)
        let trash = chore("Müll rausbringen", .interval, interval: 3, points: 2, due: today, order: 3)
        let dishes = chore("Spülmaschine ausräumen", .interval, interval: 1, points: 1, due: today, order: 4)
        context.insert(TodoTask(listID: list.id, title: "Glühbirne im Flur kaufen", sortOrder: 5))

        func done(_ task: TodoTask, by user: UUID, dueOn: String, hoursAgo: Double) {
            let completion = TaskCompletion(householdID: household, listID: list.id, taskID: task.id)
            completion.userID = user
            completion.title = task.title
            completion.points = task.points
            completion.dueOn = dueOn
            completion.createdAt = Date.now.addingTimeInterval(-hoursAgo * 3600)
            completion.doneOn = PlainDay.string(from: completion.createdAt)
            completion.nextDueSet = task.nextDue ?? today
            context.insert(completion)
        }
        done(trash, by: me, dueOn: today, hoursAgo: 0.5)
        done(dishes, by: anna, dueOn: day(-1), hoursAgo: 20)
        done(towels, by: ben, dueOn: day(-3), hoursAgo: 72)
        done(bath, by: anna, dueOn: day(-7), hoursAgo: 7 * 24)
        done(saturday, by: me, dueOn: day(-5), hoursAgo: 5 * 24 + 3)
        done(dishes, by: me, dueOn: day(-2), hoursAgo: 44)
        try? context.save()
        SyncCoordinator.shared.useDemoState(sharedListIDs: [list.id])
    }
}
#endif
