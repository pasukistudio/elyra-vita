import Foundation
import OSLog
import SwiftData
import UserNotifications

enum HabitNotificationAction {
    static let categoryIdentifier = "habit-reminder"
    static let done = "habit-done"
    static let snooze = "habit-snooze"
    nonisolated static let habitIDKey = "habitID"
    /// Ein Tipp auf eine Mitteilung: die App öffnet den Bereich aus `NotificationRoute`.
    static let openPlanningNotification = Notification.Name("de.pasukistudio.elyra-vita.openPlanning")
    static let snoozeMinutes = 10
    /// Beginnt bewusst nicht mit „habit-“: Das neue Planen der Erinnerungen
    /// entfernt alle „habit-“-Anfragen und würde die spätere Erinnerung löschen.
    static let snoozePrefix = "snooze-habit-"
}

/// Führt die Aktionen der Gewohnheits-Mitteilung aus, ohne die App zu öffnen.
@MainActor
enum HabitNotificationActionHandler {
    enum Outcome: Equatable {
        case completed
        case alreadyCompleted
        case habitMissing
        case snoozed
        case ignored
    }

    private static let logger = Logger.vita("HabitNotificationActions")

    /// Nutzt den gemeinsamen Container der App (auch bei einem Start im Hintergrund).
    /// `reminderDate` ist der Zeitpunkt der Erinnerung: „Erledigt“ gilt für deren
    /// Tag, auch wenn erst nach Mitternacht getippt wird.
    static func handle(
        actionIdentifier: String,
        habitID idText: String?,
        title: String,
        body: String,
        notificationIdentifier: String,
        reminderDate: Date? = nil,
        now: Date = .now,
        center: UNUserNotificationCenter = .current(),
        makeContainer: @MainActor () throws -> ModelContainer = AppModelContainer.shared,
        reschedule: @MainActor (ModelContext) async -> Void = rescheduleReminders(in:)
    ) async -> Outcome {
        guard let idText, let habitID = UUID(uuidString: idText) else { return .ignored }
        switch actionIdentifier {
        case HabitNotificationAction.done:
            do {
                // Der Hauptkontext ist derselbe, den die Oberfläche anzeigt.
                let context = try makeContainer().mainContext
                let outcome = try complete(habitID: habitID, in: context, now: reminderDate ?? now)
                center.removeDeliveredNotifications(withIdentifiers: [notificationIdentifier])
                center.removePendingNotificationRequests(
                    withIdentifiers: [HabitNotificationAction.snoozePrefix + idText]
                )
                // Wie beim Abhaken in der App: weitere Erinnerungen für den
                // erledigten Tag fallen weg.
                if outcome == .completed { await reschedule(context) }
                return outcome
            } catch {
                logger.error("Abschluss aus Mitteilung fehlgeschlagen: \(error.localizedDescription, privacy: .public)")
                return .ignored
            }
        case HabitNotificationAction.snooze:
            await snooze(idText: idText, title: title, body: body, center: center)
            return .snoozed
        default:
            return .ignored
        }
    }

    /// Plant die Erinnerungen aller Gewohnheiten mit den neuen Abschlüssen neu.
    static func rescheduleReminders(in context: ModelContext) async {
        let habits = (try? context.fetch(FetchDescriptor<Habit>())) ?? []
        let completions = (try? context.fetch(FetchDescriptor<HabitCompletion>())) ?? []
        _ = await HabitNotificationService.synchronize(habits: habits, completions: completions)
    }

    /// Gleicher Weg wie das Abhaken in der Liste: ein Abschluss pro Gewohnheit und Tag.
    static func complete(habitID: UUID, in context: ModelContext, now: Date) throws -> Outcome {
        let habits = try context.fetch(FetchDescriptor<Habit>(predicate: #Predicate { $0.id == habitID }))
        guard let habit = habits.first, !habit.isArchived else { return .habitMissing }
        let completions = try context.fetch(
            FetchDescriptor<HabitCompletion>(predicate: #Predicate { $0.habitID == habitID })
        )
        let calendar = Calendar.current
        if completions.contains(where: { calendar.isDate($0.day, inSameDayAs: now) }) {
            return .alreadyCompleted
        }
        context.insert(HabitCompletion(habitID: habitID, day: now))
        try context.save()
        return .completed
    }

    static func snoozeRequest(idText: String, title: String, body: String) -> UNNotificationRequest {
        let copy = UNMutableNotificationContent()
        copy.title = title
        copy.body = body
        copy.sound = .default
        copy.categoryIdentifier = HabitNotificationAction.categoryIdentifier
        copy.userInfo = [HabitNotificationAction.habitIDKey: idText]
        return UNNotificationRequest(
            identifier: HabitNotificationAction.snoozePrefix + idText,
            content: copy,
            trigger: UNTimeIntervalNotificationTrigger(
                timeInterval: TimeInterval(HabitNotificationAction.snoozeMinutes * 60),
                repeats: false
            )
        )
    }

    private static func snooze(
        idText: String,
        title: String,
        body: String,
        center: UNUserNotificationCenter
    ) async {
        let request = snoozeRequest(idText: idText, title: title, body: body)
        do {
            try await center.add(request)
        } catch {
            logger.error("Spätere Erinnerung fehlgeschlagen: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// Bereich, den ein Tipp auf eine Mitteilung öffnen soll. Beim Kaltstart kommt
/// die Antwort, bevor die Oberfläche zuhört; sie holt den Wunsch beim Erscheinen ab.
@MainActor
enum NotificationRoute {
    private(set) static var pending: PlanningArea?

    static func request(_ area: PlanningArea, notifying center: NotificationCenter = .default) {
        pending = area
        center.post(name: HabitNotificationAction.openPlanningNotification, object: nil)
    }

    static func take() -> PlanningArea? {
        defer { pending = nil }
        return pending
    }
}

/// Empfängt die Antworten auf Mitteilungen. Muss beim Start gesetzt sein, weil
/// iOS die App für eine Aktion im Hintergrund startet.
///
/// Die Methoden laufen bewusst auf dem Hauptthread: iOS ruft am Ende den
/// Abschluss-Block auf, und UIKit verlangt dafür den Hauptthread. Liefen sie
/// außerhalb (`nonisolated async`), käme der Block aus einem Hintergrund-Thread
/// und die App stürzte nach dem Antippen einer Mitteilung ab.
final class HabitNotificationResponder: NSObject, UNUserNotificationCenterDelegate {
    @MainActor static let shared = HabitNotificationResponder()

    @MainActor
    static func install() {
        HabitNotificationService.registerCategory()
        UNUserNotificationCenter.current().delegate = shared
    }

    @MainActor
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    /// Haushaltsaufgaben: Push vom Server oder lokale Erinnerung („chore-…“).
    nonisolated static func opensTasks(identifier: String, userInfo: [AnyHashable: Any]) -> Bool {
        PushPayload.isChores(userInfo) || identifier.hasPrefix(ChoreReminders.prefix)
    }

    /// Aktionen wie „Erledigt“ arbeiten erst zu Ende; danach erst gibt iOS
    /// die App im Hintergrund wieder frei.
    @MainActor
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let action = response.actionIdentifier
        let content = response.notification.request.content
        let identifier = response.notification.request.identifier
        if action == UNNotificationDefaultActionIdentifier {
            let opensTasks = Self.opensTasks(identifier: identifier, userInfo: content.userInfo)
            NotificationRoute.request(opensTasks ? .todos : .habits)
            return
        }
        _ = await HabitNotificationActionHandler.handle(
            actionIdentifier: action,
            habitID: content.userInfo[HabitNotificationAction.habitIDKey] as? String,
            title: content.title,
            body: content.body,
            notificationIdentifier: identifier,
            reminderDate: response.notification.date
        )
    }
}
