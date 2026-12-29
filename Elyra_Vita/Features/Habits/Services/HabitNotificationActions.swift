import Foundation
import OSLog
import SwiftData
import UserNotifications

enum HabitNotificationAction {
    static let categoryIdentifier = "habit-reminder"
    static let done = "habit-done"
    static let snooze = "habit-snooze"
    nonisolated static let habitIDKey = "habitID"
    /// Ein Tipp auf eine Mitteilung: die App öffnet das Ziel aus `NotificationRoute`.
    static let openSectionNotification = Notification.Name("de.pasukistudio.elyra-vita.openSection")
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
        await HabitNotificationService.reschedule(in: context)
    }

    /// Gleicher Weg wie das Abhaken in der Liste: ein Abschluss pro Gewohnheit und Tag.
    /// Eine Mitteilung von vor dem Zusammenlegen trägt noch die alte ID (`HabitMergeAliases`).
    static func complete(
        habitID: UUID, in context: ModelContext, now: Date, defaults: UserDefaults = .standard
    ) throws -> Outcome {
        guard let habit = try HabitMergeAliases.habit(habitID, in: context, defaults: defaults),
              !habit.isArchived else { return .habitMissing }
        let completions = try HabitCompletionStore.completions(of: habit.id, in: context)
        guard HabitCompletionStore.setDone(true, habit: habit, day: now, completions: completions, in: context) else {
            return .alreadyCompleted
        }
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

/// Ziel, das ein Tipp auf eine Mitteilung öffnen soll. Beim Kaltstart kommt
/// die Antwort, bevor die Oberfläche zuhört; sie holt den Wunsch beim Erscheinen ab.
@MainActor
enum NotificationRoute {
    private(set) static var pending: NotificationTarget?

    static func request(_ target: NotificationTarget, notifying center: NotificationCenter = .default) {
        pending = target
        center.post(name: HabitNotificationAction.openSectionNotification, object: nil)
    }

    static func take() -> NotificationTarget? {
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
        let userInfo = notification.request.content.userInfo
        // Das Neue gleich holen, damit ein Tipp auch die richtige Liste findet.
        if PushPayload.listArea(userInfo) != nil {
            Task { await SyncCoordinator.shared.syncSoon() }
        }
        // Kein Banner über der Liste selbst.
        let isVisible = Self.isAlreadyVisible(userInfo: userInfo, households: ListNews.shared.fullyVisibleHouseholds)
        return isVisible ? [] : [.banner, .list, .sound]
    }

    /// `households`: Haushalte, deren ganzer Einkauf gerade zu sehen ist.
    nonisolated static func isAlreadyVisible(userInfo: [AnyHashable: Any], households: Set<UUID>) -> Bool {
        guard PushPayload.listArea(userInfo) == .shopping, let household = PushPayload.household(userInfo) else { return false }
        return households.contains(household)
    }

    /// Haushaltsaufgaben: Push vom Server oder lokale Erinnerung („chore-…“).
    nonisolated static func opensTasks(identifier: String, userInfo: [AnyHashable: Any]) -> Bool {
        PushPayload.isChores(userInfo) || identifier.hasPrefix(ChoreReminders.prefix)
    }

    /// Tab, den ein Tipp öffnet. Bei einer Art vom Server, die diese
    /// Version nicht kennt, öffnet sich nur die App.
    nonisolated static func section(identifier: String, userInfo: [AnyHashable: Any]) -> AppSection? {
        if opensTasks(identifier: identifier, userInfo: userInfo) { return .tasks }
        return PushPayload.kind(userInfo) == nil ? .habits : PushPayload.listArea(userInfo)
    }

    /// Tab und Angaben, mit denen sich die passende Liste finden lässt.
    nonisolated static func target(identifier: String, userInfo: [AnyHashable: Any]) -> NotificationTarget? {
        guard let section = section(identifier: identifier, userInfo: userInfo) else { return nil }
        var tasks = PushPayload.done(from: userInfo).map(\.taskID)
        if let task = ChoreReminders.task(inIdentifier: identifier) { tasks.append(task) }
        return NotificationTarget(section: section, tasks: tasks, household: PushPayload.household(userInfo))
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
            if let target = Self.target(identifier: identifier, userInfo: content.userInfo) {
                NotificationRoute.request(target)
            }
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
