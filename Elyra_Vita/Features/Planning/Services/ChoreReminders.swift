import Foundation
import OSLog
import SwiftData
import UserNotifications

/// Lokale Erinnerungen an Aufgaben mit Punkten, auf jedem Gerät selbst geplant.
///
/// Grenze ohne Push: Hat jemand anderes schon abgehakt und wurde die App hier
/// seitdem nicht geöffnet, kommt die Erinnerung trotzdem. Nach jedem Abgleich
/// wird neu geplant.
@MainActor
enum ChoreReminders {
    static let prefix = "chore-"
    /// Die Gewohnheiten brauchen die meisten der 64 möglichen Erinnerungen.
    static let limit = 12
    private static let logger = Logger.vita("ChoreReminders")

    struct Planned: Equatable {
        let taskID: UUID
        let title: String
        let body: String
        let date: Date
    }

    /// Welche Erinnerungen anstehen: je Aufgabe die nächste Fälligkeit zur
    /// eingestellten Uhrzeit, wenn sie noch nicht vorbei und noch nicht abgehakt ist.
    static func plan(
        tasks: [TodoTask], lists: [TodoList], completions: [TaskCompletion],
        now: Date = .now, calendar: Calendar = .current
    ) -> [Planned] {
        let pointLists = Dictionary(
            lists.filter { $0.countsPoints && !$0.isArchived }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
        let planned = tasks.compactMap { task -> Planned? in
            guard let list = pointLists[task.listID], task.isChore(in: list),
                  let minutes = task.reminderMinutes, let due = task.nextDue,
                  let day = PlainDay.date(from: due, calendar: calendar),
                  let date = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day),
                  date > now,
                  !completions.contains(where: { $0.taskID == task.id && $0.dueOn == due }) else { return nil }
            return Planned(
                taskID: task.id,
                title: list.name,
                body: "\(task.title) ist fällig (\(ChoreFormat.points(task.points)))",
                date: date
            )
        }
        return Array(planned.sorted { $0.date < $1.date }.prefix(limit))
    }

    static func refresh(in context: ModelContext) async {
        let tasks = (try? context.fetch(FetchDescriptor<TodoTask>())) ?? []
        let lists = (try? context.fetch(FetchDescriptor<TodoList>())) ?? []
        let completions = (try? context.fetch(FetchDescriptor<TaskCompletion>())) ?? []
        let planned = plan(tasks: tasks, lists: lists, completions: completions)

        await removeAll()
        guard !planned.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else { return }
        for item in planned {
            let content = UNMutableNotificationContent()
            content.title = item.title
            content.body = item.body
            content.sound = .default
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: item.date)
            let request = UNNotificationRequest(
                identifier: prefix + SyncFormat.key(item.taskID),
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

    static func removeAll() async {
        let center = UNUserNotificationCenter.current()
        let ids = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
    }
}
