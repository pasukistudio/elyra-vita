#if DEBUG
import Foundation
import SwiftData

/// Beispieldaten für Bildschirmfotos der Haushaltspunkte, ohne Konto und
/// Server. Nur mit leerem Speicher im Arbeitsspeicher (`--uitest-in-memory`)
/// und `--demo-household-points`; in Release-Builds gibt es das nicht.
@MainActor
enum ChoreDemo {
    static let launchArgument = "--demo-household-points"
    /// Dazu: nur zwei Personen, für das Tauziehen.
    static let duelArgument = "--demo-duel"

    static func seedIfRequested(_ result: Result<ModelContainer, Error>) {
        guard AppModelContainer.usesInMemoryStore,
              ProcessInfo.processInfo.arguments.contains(launchArgument),
              case let .success(container) = result else { return }
        let context = container.mainContext
        let isDuel = ProcessInfo.processInfo.arguments.contains(duelArgument)
        let me = UUID(), anna = UUID(), household = UUID()
        let ben = isDuel ? anna : UUID()
        ChoreNames.demoMe = me
        ChoreNames.demoNames = isDuel ? [anna: "Anna"] : [anna: "Anna", ben: "Ben"]

        let today = PlainDay.string(from: .now)
        func day(_ offset: Int) -> String { PlainDay.adding(offset, to: today) ?? today }

        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        context.insert(list)

        func chore(_ title: String, _ recurrence: TodoRecurrence, weekdays: [Int] = [], interval: Int = 1, times: Int = 1,
                   points: Int, due: String?, reminder: Int? = nil, order: Int) -> TodoTask {
            let task = TodoTask(listID: list.id, title: title, sortOrder: order)
            task.updateSchedule(recurrence: recurrence, weekdays: WeekdayMask.of(weekdays), intervalDays: interval,
                                times: times, points: points, reminderMinutes: reminder, today: today)
            if let due { task.nextDue = due }
            context.insert(task)
            return task
        }
        let laundry = chore("Wäsche waschen", .weekly, weekdays: [1, 4, 6], points: 3, due: nil, reminder: 9 * 60, order: 0)
        let towels = chore("Handtücher wechseln", .interval, interval: 2, points: 1, due: day(-1), order: 1)
        let bath = chore("Bad putzen", .weekly, weekdays: PlainDay.isoWeekday(of: today).map { [$0] } ?? [], points: 4, due: today, reminder: 18 * 60, order: 2)
        let trash = chore("Müll rausbringen", .interval, interval: 3, points: 2, due: today, order: 3)
        // Selbst gewählt, auch unter den fälligen auf Heute; sonst automatisch.
        bath.update(symbolName: "bathtub.fill", colorName: "cyan")
        trash.update(colorName: "brown")
        // Bei Bedarf: die Waschmaschine wurde heute mehrmals ausgeräumt.
        let dishes = chore("Spülmaschine ausräumen", .onDemand, points: 1, due: nil, order: 4)
        let washer = chore("Waschmaschine ausräumen", .onDemand, points: 2, due: nil, order: 9)
        // x-mal pro Woche oder Monat: Pflanzen gießen wird knapp (so viele Tage
        // wie offene Haken), Saugen ist halb geschafft, der Kühlschrank offen.
        let daysLeft = 8 - (PlainDay.isoWeekday(of: today) ?? 1)
        let vacuum = chore("Staubsaugen", .perWeek, times: 2, points: 2, due: nil, order: 5)
        chore("Pflanzen gießen", .perWeek, times: daysLeft, points: 1, due: nil, reminder: 19 * 60, order: 6)
            .update(colorName: "green")
        _ = chore("Kühlschrank auswischen", .perMonth, times: 1, points: 3, due: nil, order: 7)
        context.insert(TodoTask(listID: list.id, title: "Glühbirne im Flur kaufen", sortOrder: 8))
        // Einmalig: ohne Datum, mit Datum in ein paar Tagen und heute von Ben erledigt.
        func once(_ title: String, points: Int, inDays: Int?, order: Int) -> TodoTask {
            let task = TodoTask(listID: list.id, title: title, sortOrder: order)
            task.dueDate = inDays.flatMap { Calendar.current.date(byAdding: .day, value: $0, to: Calendar.current.startOfDay(for: .now)) }
            task.updateSchedule(recurrence: .once, weekdays: 0, intervalDays: 1, points: points,
                                reminderMinutes: inDays == nil ? nil : 10 * 60, today: today)
            context.insert(task)
            return task
        }
        once("Schreibtisch aufbauen", points: 5, inDays: nil, order: 10)
            .update(symbolName: "wrench.and.screwdriver.fill", colorName: "orange")
        _ = once("Regal anbringen", points: 3, inDays: 3, order: 11)
        let lamp = once("Lampe im Flur aufhängen", points: 2, inDays: 0, order: 12)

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
        done(lamp, by: ben, dueOn: today, hoursAgo: 1)
        done(dishes, by: anna, dueOn: day(-1), hoursAgo: 20)
        done(washer, by: anna, dueOn: today, hoursAgo: 0.2)
        done(washer, by: me, dueOn: today, hoursAgo: 0.1)
        done(towels, by: ben, dueOn: day(-3), hoursAgo: 72)
        done(bath, by: anna, dueOn: day(-7), hoursAgo: 7 * 24)
        done(laundry, by: me, dueOn: day(-5), hoursAgo: 5 * 24 + 3)
        done(dishes, by: me, dueOn: day(-2), hoursAgo: 44)
        if daysLeft < 7 { done(vacuum, by: anna, dueOn: day(-1), hoursAgo: 22) }

        // Frühere Monate für den Rückblick: ein Sieg von Anna, ein Gleichstand.
        func earlier(_ monthsAgo: Int, day: Int, by user: UUID, _ task: TodoTask) {
            let calendar = Calendar.current
            guard let month = calendar.date(byAdding: .month, value: -monthsAgo, to: .now),
                  let start = calendar.dateInterval(of: .month, for: month)?.start,
                  let date = calendar.date(byAdding: .day, value: day - 1, to: start) else { return }
            done(task, by: user, dueOn: PlainDay.string(from: date), hoursAgo: Date.now.timeIntervalSince(date) / 3600 - 12)
        }
        earlier(1, day: 3, by: anna, bath)
        earlier(1, day: 9, by: anna, laundry)
        earlier(1, day: 12, by: me, laundry)
        earlier(1, day: 20, by: ben, trash)
        earlier(2, day: 5, by: me, bath)
        earlier(2, day: 8, by: ben, bath)
        earlier(2, day: 15, by: anna, towels)
        try? context.save()
        SyncCoordinator.shared.useDemoState(sharedListIDs: [list.id])

        // Preise: dieser Monat und der Sieg von Anna im Vormonat.
        let current = ChoreScoreboard.monthKey(for: .now)
        let previous = Calendar.current.date(byAdding: .month, value: -1, to: .now)
            .map { ChoreScoreboard.monthKey(for: $0) } ?? current
        ChorePrizes.shared.useDemo([
            ChorePrizeRules.cacheKey(list: list.id, month: current): "Pizza ausgeben",
            ChorePrizeRules.cacheKey(list: list.id, month: previous): "Kinoabend aussuchen",
        ])
    }
}
#endif
