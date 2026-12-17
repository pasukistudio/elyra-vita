@testable import Elyra_Vita
import Foundation
import SwiftData
import XCTest

// MARK: - TempoTests

/// Schnellere Rechnungen müssen dasselbe liefern wie die bisherigen. Die
/// Messungen geben vorher und nachher aus, damit man den Gewinn sieht.
@MainActor
final class TempoTests: XCTestCase {
    // MARK: Gewohnheiten

    /// Zwei Jahre Abschlüsse für zwölf Gewohnheiten, mit Doppeln am selben Tag.
    private func habitHistory() -> (habits: [Habit], completions: [HabitCompletion], today: Date) {
        let calendar = Calendar.current
        let today = Date.now
        let habits = (0..<12).map { Habit(name: "Gewohnheit \($0)") }
        var completions: [HabitCompletion] = []
        for (offset, habit) in habits.enumerated() {
            for dayBack in 0..<730 where (dayBack + offset) % 3 != 0 {
                let day = calendar.date(byAdding: .day, value: -dayBack, to: today)!
                completions.append(HabitCompletion(habitID: habit.id, day: day))
                if dayBack % 50 == 0 {
                    completions.append(HabitCompletion(habitID: habit.id, day: day))
                }
            }
        }
        return (habits, completions, today)
    }

    func testCompletionIndexMatchesPerHabitFiltering() {
        let (habits, completions, today) = habitHistory()
        let index = HabitCompletionIndex(completions, day: today)

        for habit in habits {
            let old = Set(completions.filter { $0.habitID == habit.id }.map { Calendar.current.startOfDay(for: $0.day) })
            XCTAssertEqual(Set(index.days(for: habit.id)), old)
            XCTAssertEqual(index.days(for: habit.id).count, old.count, "keine Doppel")
            XCTAssertEqual(index.isDone(habit.id), HabitDayToggle.isDone(habit, on: today, completions: completions))
        }
        XCTAssertEqual(index.days(for: UUID()), [])
        XCTAssertFalse(index.isDone(UUID()))
    }

    func testCompletionIndexMeasurement() {
        let (habits, completions, today) = habitHistory()

        let clock = ContinuousClock()
        let before = clock.measure {
            // Bisher: je Karte das ganze Verzeichnis und eine lineare Suche.
            for habit in habits {
                let all = Dictionary(grouping: completions, by: \.habitID).mapValues { records in
                    Array(Set(records.map { Calendar.current.startOfDay(for: $0.day) }))
                }
                _ = all[habit.id]
                _ = completions.contains { $0.habitID == habit.id && Calendar.current.isDate($0.day, inSameDayAs: today) }
            }
        }
        let after = clock.measure {
            let index = HabitCompletionIndex(completions, day: today)
            for habit in habits {
                _ = index.days(for: habit.id)
                _ = index.isDone(habit.id)
            }
        }
        print("Messung Gewohnheiten (\(completions.count) Abschlüsse): vorher \(before), nachher \(after)")
        XCTAssertLessThan(after, before)
    }

    // MARK: Aufgaben mit Punkten

    /// 30 Aufgaben (davon 6 „bei Bedarf“, mehrmals täglich), ein Jahr Erledigungen.
    private func choreHistory() -> (list: TodoList, tasks: [TodoTask], completions: [TaskCompletion], today: String) {
        let calendar = Calendar.current
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        let today = PlainDay.string(from: .now)
        var tasks: [TodoTask] = []
        var completions: [TaskCompletion] = []
        for number in 0..<30 {
            let task = TodoTask(listID: list.id, title: "Aufgabe \(number)")
            let recurrence: TodoRecurrence = number % 5 == 0 ? .onDemand : (number % 7 == 0 ? .perWeek : .weekly)
            task.updateSchedule(recurrence: recurrence, weekdays: 0b0000010, intervalDays: 1, times: 3, points: 2,
                                reminderMinutes: nil, today: today)
            tasks.append(task)
            for dayBack in stride(from: 0, to: 365, by: recurrence == .onDemand ? 1 : 7) {
                let date = calendar.date(byAdding: .day, value: -dayBack, to: .now)!
                for tick in 0..<(recurrence == .onDemand ? 3 : 1) {
                    let done = TaskCompletion(householdID: UUID(), listID: list.id, taskID: task.id)
                    done.doneOn = PlainDay.string(from: date)
                    done.dueOn = dayBack == 0 && tick == 0 ? (task.nextDue ?? done.doneOn) : done.doneOn
                    done.createdAt = date.addingTimeInterval(Double(tick) * 600)
                    // Eine ausgelassene Runde (null Punkte).
                    done.points = number == 3 && dayBack == 0 ? 0 : 2
                    completions.append(done)
                }
            }
        }
        return (list, tasks, completions, today)
    }

    func testChoreGroupsWithIndexMatchPlainFiltering() {
        let (list, tasks, completions, today) = choreHistory()
        let index = TaskCompletionIndex(completions)
        let plain = ChoreDayGroups(tasks, in: list, completions: completions, today: today)
        let grouped = ChoreDayGroups(tasks, in: list, index: index, today: today)

        XCTAssertEqual(grouped.due.map(\.id), plain.due.map(\.id))
        XCTAssertEqual(grouped.thisWeek.map(\.id), plain.thisWeek.map(\.id))
        XCTAssertEqual(grouped.onDemand.map(\.id), plain.onDemand.map(\.id))
        XCTAssertEqual(grouped.later.map(\.id), plain.later.map(\.id))
        XCTAssertEqual(grouped.doneToday.map(\.id), plain.doneToday.map(\.id))
        XCTAssertEqual(
            grouped.ticks(index: index, me: nil, today: today).map(\.id),
            plain.ticks(completions: completions, me: nil, today: today).map(\.id)
        )
        XCTAssertFalse(grouped.ticks(index: index, me: nil, today: today).isEmpty)
        for task in tasks {
            let all = ChoreRowState.make(for: task, completions: completions, me: nil, isWorking: false)
            let own = ChoreRowState.make(for: task, completions: index[task.id], me: nil, isWorking: false)
            XCTAssertEqual(own.last?.id, all.last?.id)
            XCTAssertEqual(own.isDoneForCurrentDue, all.isDoneForCurrentDue)
            XCTAssertEqual(own.isOverdue, all.isOverdue)
            XCTAssertEqual(own.doneToday?.id, all.doneToday?.id)
        }
    }

    func testChoreListMeasurement() {
        let (list, tasks, completions, today) = choreHistory()
        let clock = ContinuousClock()
        let before = clock.measure {
            // Bisher je Darstellung: Einteilung zweimal, jede Zeile über alle Erledigungen.
            _ = ChoreDayGroups(tasks, in: list, completions: completions, today: today).openCount
            let groups = ChoreDayGroups(tasks, in: list, completions: completions, today: today)
            _ = groups.ticks(completions: completions, me: nil, today: today)
            for task in tasks {
                _ = ChoreRowState.make(for: task, completions: completions, me: nil, isWorking: false)
            }
        }
        let after = clock.measure {
            let index = TaskCompletionIndex(completions)
            let groups = ChoreDayGroups(tasks, in: list, index: index, today: today)
            _ = groups.openCount
            _ = groups.ticks(index: index, me: nil, today: today)
            for task in tasks {
                _ = ChoreRowState.make(for: task, completions: index[task.id], me: nil, isWorking: false)
            }
        }
        print("Messung Aufgaben (\(completions.count) Erledigungen): vorher \(before), nachher \(after)")
        XCTAssertLessThan(after, before)
    }

    func testWatchChoreItemsMeasurement() {
        let (_, tasks, completions, today) = choreHistory()
        let items = WatchListIntake.choreItems(tasks, completions: completions, today: today, me: nil, now: .now)
        XCTAssertFalse(items.isEmpty)
        let clock = ContinuousClock()
        let duration = clock.measure {
            _ = WatchListIntake.choreItems(tasks, completions: completions, today: today, me: nil, now: .now)
        }
        print("Messung Uhr-Aufgaben (\(completions.count) Erledigungen): \(duration)")
    }

    // MARK: Erinnerungen

    func testChoreRemindersOnlyReplanWhenSomethingDiffers() {
        let task = UUID()
        let date = Date.now.addingTimeInterval(3600)
        let planned = [ChoreReminders.Planned(taskID: task, day: "2026-12-17", title: "Haushalt", body: "Bad ist fällig", date: date)]
        let same = ChoreReminders.Scheduled(
            id: ChoreReminders.identifier(task: task, day: "2026-12-17"), title: "Haushalt", body: "Bad ist fällig",
            date: ChoreReminders.triggerComponents(date)
        )
        XCTAssertTrue(ChoreReminders.isUpToDate(pending: [same], planned: planned))
        XCTAssertTrue(ChoreReminders.isUpToDate(pending: [], planned: []))

        // Fehlt, zu viel, anderer Text oder andere Zeit: neu planen.
        XCTAssertFalse(ChoreReminders.isUpToDate(pending: [], planned: planned))
        XCTAssertFalse(ChoreReminders.isUpToDate(pending: [same], planned: []))
        let otherText = ChoreReminders.Scheduled(id: same.id, title: same.title, body: "Bad ist fällig (2 Punkte)", date: same.date)
        XCTAssertFalse(ChoreReminders.isUpToDate(pending: [otherText], planned: planned))
        let otherTime = ChoreReminders.Scheduled(
            id: same.id, title: same.title, body: same.body,
            date: ChoreReminders.triggerComponents(date.addingTimeInterval(600))
        )
        XCTAssertFalse(ChoreReminders.isUpToDate(pending: [otherTime], planned: planned))
        let otherID = ChoreReminders.Scheduled(
            id: ChoreReminders.identifier(task: UUID(), day: "2026-12-17"), title: same.title, body: same.body, date: same.date
        )
        XCTAssertFalse(ChoreReminders.isUpToDate(pending: [otherID], planned: planned))
    }

    /// Anstöße kurz hintereinander teilen sich einen Lauf; einer danach startet
    /// einen eigenen, damit spätere Änderungen nicht fehlen.
    func testHabitRescheduleCallsShareOneRun() async throws {
        let context = ModelContext(try TestStore.inMemory())
        let before = HabitNotificationService.rescheduleRuns
        async let first = HabitNotificationService.reschedule(in: context)
        async let second = HabitNotificationService.reschedule(in: context)
        let results = await [first, second]
        XCTAssertEqual(results.map(\.failedCount), [0, 0])
        XCTAssertEqual(HabitNotificationService.rescheduleRuns, before + 1)
        await HabitNotificationService.reschedule(in: context)
        XCTAssertEqual(HabitNotificationService.rescheduleRuns, before + 2)
    }
}
