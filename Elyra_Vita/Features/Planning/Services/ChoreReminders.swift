import Foundation
import OSLog
import SwiftData
import UserNotifications

/// Lokale Erinnerungen an Aufgaben mit Punkten, auf jedem Gerät selbst geplant.
///
/// Nach jedem Abgleich wird neu geplant, wenn sich etwas geändert hat. Hakt jemand anderes ab, zieht ein
/// Hintergrund-Push die Erinnerung zurück (`retract`). Den stellt iOS aber
/// nicht immer zu (gedrosselt, oder die App wurde weggewischt): Dann kommt die
/// Erinnerung trotzdem, wie ohne Push.
@MainActor
enum ChoreReminders {
    nonisolated static let prefix = "chore-"
    /// Die Gewohnheiten brauchen die meisten der 64 möglichen Erinnerungen.
    static let limit = 12
    private static let logger = Logger.vita("ChoreReminders")

    struct Planned: Equatable {
        let taskID: UUID
        /// Der Tag der Runde ("2026-12-19").
        let day: String
        let title: String
        let body: String
        let date: Date
    }

    /// Wie weit voraus Runden an mehreren Wochentagen geplant werden. Die
    /// weiteren Tage kommen dazu, damit auch ohne Öffnen der App am nächsten
    /// gewählten Tag erinnert wird.
    static let horizonDays = 6

    /// Welche Erinnerungen anstehen: je Aufgabe die nächste Fälligkeit zur
    /// eingestellten Uhrzeit, bei mehreren Wochentagen auch die weiteren
    /// gewählten Tage der kommenden Woche, wenn sie noch nicht vorbei und noch
    /// nicht abgehakt sind.
    static func plan(
        tasks: [TodoTask], lists: [TodoList], completions: [TaskCompletion],
        now: Date = .now, calendar: Calendar = .current
    ) -> [Planned] {
        let pointLists = Dictionary(
            lists.filter { $0.countsPoints && !$0.isArchived }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
        let today = PlainDay.string(from: now, calendar: calendar)
        let index = TaskCompletionIndex(completions)
        let planned = tasks.flatMap { task -> [Planned] in
            // Bei Bedarf ist nie etwas fällig: keine Erinnerung.
            if task.recurrence == .onDemand { return [] }
            let completions = index[task.id]
            if task.recurrence == .once {
                guard let list = pointLists[task.listID], task.isChore(in: list) else { return [] }
                return onceReminder(task, list: list, completions: completions, now: now, calendar: calendar)
            }
            if task.recurrence.isCount {
                guard let list = pointLists[task.listID], task.isChore(in: list) else { return [] }
                return countReminders(task, list: list, completions: completions, today: today, now: now, calendar: calendar)
            }
            guard let list = pointLists[task.listID], task.isChore(in: list),
                  let minutes = task.reminderMinutes, let due = task.nextDue,
                  let through = PlainDay.adding(horizonDays, to: max(due, today)) else { return [] }
            let days = TodoRecurrenceRules.upcomingDays(
                recurrence: task.recurrence, weekdays: task.weekdays, nextDue: due, through: through
            )
            return days.compactMap { day -> Planned? in
                guard let start = PlainDay.date(from: day, calendar: calendar),
                      let date = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: start),
                      date > now,
                      !completions.contains(where: { $0.taskID == task.id && $0.dueOn == day }) else { return nil }
                return Planned(
                    taskID: task.id,
                    day: day,
                    title: list.name,
                    body: "\(task.title) ist fällig (\(ChoreFormat.points(task.points)))",
                    date: date
                )
            }
        }
        return Array(planned.sorted { $0.date < $1.date }.prefix(limit))
    }

    /// Einmalig: am Datum der Aufgabe zur eingestellten Uhrzeit, solange sie
    /// offen ist. Ohne Datum keine. Die Kennung trägt den Beginn des Plans
    /// (`nextDue`), denn den nennt auch der Haken (`due_on`), mit dem ein Push
    /// die Erinnerung zurückzieht.
    static func onceReminder(
        _ task: TodoTask, list: TodoList, completions: [TaskCompletion], now: Date, calendar: Calendar
    ) -> [Planned] {
        guard let minutes = task.reminderMinutes, let planStart = task.nextDue,
              !task.isOnceDone(completions: completions),
              let day = task.onceDay(calendar: calendar),
              let start = PlainDay.date(from: day, calendar: calendar),
              let date = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: start),
              date > now else { return [] }
        return [Planned(
            taskID: task.id,
            day: planStart,
            title: list.name,
            body: "\(task.title) ist fällig (\(ChoreFormat.points(task.points)))",
            date: date
        )]
    }

    /// x-mal pro Woche/Monat: nur an Tagen, an denen es knapp ist (es bleiben
    /// nicht mehr Tage als offene Haken), angenommen, bis dahin hakt niemand
    /// mehr ab. Nach jedem Abgleich wird neu geplant. Auch der Beginn des
    /// nächsten Zeitraums zählt, wenn er im Blick liegt.
    static func countReminders(
        _ task: TodoTask, list: TodoList, completions: [TaskCompletion], today: String, now: Date, calendar: Calendar
    ) -> [Planned] {
        guard let minutes = task.reminderMinutes else { return [] }
        let mine = completions.filter { $0.taskID == task.id }
        return (0 ... horizonDays).compactMap { offset -> Planned? in
            guard let day = PlainDay.adding(offset, to: today),
                  let count = ChoreCount(
                      recurrence: task.recurrence, times: task.times, planStart: task.nextDue,
                      doneOn: mine.map(\.doneOn), dueOn: mine.map(\.dueOn), today: day
                  ),
                  count.isTight, day >= count.planStart,
                  let start = PlainDay.date(from: day, calendar: calendar),
                  let date = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: start),
                  date > now else { return nil }
            let open = count.remaining == 1 ? "noch einmal" : "noch \(count.remaining)-mal"
            return Planned(
                taskID: task.id,
                day: day,
                title: list.name,
                body: "\(task.title): \(open) \(count.recurrence.currentPeriod) (\(ChoreFormat.points(task.points)))",
                date: date
            )
        }
    }

    static func refresh(in context: ModelContext) async {
        let tasks = (try? context.fetch(FetchDescriptor<TodoTask>())) ?? []
        let lists = (try? context.fetch(FetchDescriptor<TodoList>())) ?? []
        let completions = (try? context.fetch(FetchDescriptor<TaskCompletion>())) ?? []
        let planned = plan(tasks: tasks, lists: lists, completions: completions)
        let center = UNUserNotificationCenter.current()

        // Steht schon genau das an, bleibt es: Nach jedem Abgleich (bei offener
        // App alle 45 Sekunden) neu zu planen, wäre unnötige Arbeit.
        let pending = await center.pendingNotificationRequests()
            .filter { $0.identifier.hasPrefix(prefix) }
            .map { Scheduled(id: $0.identifier, title: $0.content.title, body: $0.content.body,
                             date: ($0.trigger as? UNCalendarNotificationTrigger)?.dateComponents) }
        if isUpToDate(pending: pending, planned: planned) { return }

        await removeAll()
        guard !planned.isEmpty else { return }
        let settings = await center.notificationSettings()
        guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else { return }
        for item in planned {
            let content = UNMutableNotificationContent()
            content.title = item.title
            content.body = item.body
            content.sound = .default
            let parts = triggerComponents(item.date)
            let request = UNNotificationRequest(
                identifier: identifier(task: item.taskID, day: item.day),
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            )
            do {
                try await center.add(request)
            } catch {
                logger.error("Erinnerung nicht geplant: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Eine geplante Erinnerung, wie sie im System liegt.
    struct Scheduled: Equatable {
        let id: String
        let title: String
        let body: String
        let date: DateComponents?
    }

    static func triggerComponents(_ date: Date) -> DateComponents {
        Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    }

    /// Liegen genau die geplanten Erinnerungen an (Kennung, Text und Zeit)?
    static func isUpToDate(pending: [Scheduled], planned: [Planned]) -> Bool {
        guard pending.count == planned.count else { return false }
        let wanted = planned.map {
            Scheduled(id: identifier(task: $0.taskID, day: $0.day), title: $0.title, body: $0.body,
                      date: triggerComponents($0.date))
        }
        return Set(pending.map(\.id)) == Set(wanted.map(\.id))
            && wanted.allSatisfy { item in pending.contains(item) }
    }

    nonisolated static func identifier(task: UUID, day: String) -> String {
        prefix + SyncFormat.key(task) + "-" + day
    }

    /// Welche schon zugestellten Erinnerungen zu erledigten Aufgaben gehören
    /// (auch die von früheren, liegen gebliebenen Tagen).
    nonisolated static func deliveredToRemove(_ delivered: [String], done: [PushPayload.Done]) -> [String] {
        let tasks = Set(done.map { prefix + SyncFormat.key($0.taskID) + "-" })
        return delivered.filter { id in tasks.contains { id.hasPrefix($0) } }
    }

    /// Ein Push meldet erledigte Runden: ihre Erinnerungen fallen weg, geplante
    /// wie schon angezeigte. Danach plant der Abgleich ohnehin neu.
    static func retract(_ done: [PushPayload.Done]) async {
        guard !done.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: done.map { identifier(task: $0.taskID, day: $0.day) })
        let delivered = await center.deliveredNotifications().map(\.request.identifier)
        let remove = deliveredToRemove(delivered, done: done)
        if !remove.isEmpty { center.removeDeliveredNotifications(withIdentifiers: remove) }
    }

    static func removeAll() async {
        let center = UNUserNotificationCenter.current()
        let ids = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
    }
}
