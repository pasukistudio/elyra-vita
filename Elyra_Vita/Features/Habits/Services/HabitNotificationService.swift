import Foundation
import OSLog
import SwiftData
import UserNotifications

@MainActor
enum HabitNotificationService {
    struct ScheduleResult {
        let failedCount: Int
    }

    private static var schedulingGeneration = 0
    private static let logger = Logger.vita("HabitNotifications")

    /// Lauf, der gerade auf weitere Anstöße wartet (siehe `reschedule(in:)`).
    private static var pendingReschedule: Task<ScheduleResult, Never>?
    /// So lange werden Anstöße gesammelt. App aktiv, Abhaken und Abgleich
    /// kommen oft gleichzeitig; geplant wird dann einmal.
    static let rescheduleDelay: Duration = .milliseconds(300)
    /// Zahl der Läufe über `reschedule(in:)`, für die Tests.
    private(set) static var rescheduleRuns = 0

    /// Plant die Erinnerungen aller Gewohnheiten neu, mit frisch geladenen
    /// Daten. Anstöße kurz hintereinander teilen sich einen Lauf. Wer nach dem
    /// Laden anstößt, bekommt einen eigenen, damit keine Änderung fehlt.
    @discardableResult
    static func reschedule(in context: ModelContext) async -> ScheduleResult {
        if let pendingReschedule { return await pendingReschedule.value }
        let task = Task { @MainActor in
            try? await Task.sleep(for: rescheduleDelay)
            // Ab hier lädt dieser Lauf; spätere Anstöße starten einen neuen.
            pendingReschedule = nil
            rescheduleRuns += 1
            let habits = (try? context.fetch(FetchDescriptor<Habit>())) ?? []
            let completions = (try? context.fetch(FetchDescriptor<HabitCompletion>())) ?? []
            return await synchronize(habits: habits, completions: completions)
        }
        pendingReschedule = task
        return await task.value
    }

    static func synchronize(habits: [Habit], completions: [HabitCompletion]) async -> ScheduleResult {
        let activeHabits = habits.filter { !$0.isArchived }
        guard !activeHabits.isEmpty else {
            return await schedule(for: [], completions: completions)
        }
        guard await requestPermission() else {
            _ = await schedule(for: [], completions: completions)
            return ScheduleResult(failedCount: 0)
        }
        return await schedule(for: activeHabits, completions: completions)
    }

    static func registerCategory() {
        let done = UNNotificationAction(
            identifier: HabitNotificationAction.done,
            title: "Erledigt",
            options: []
        )
        let snooze = UNNotificationAction(
            identifier: HabitNotificationAction.snooze,
            title: "In 10 Minuten erinnern",
            options: []
        )
        let category = UNNotificationCategory(
            identifier: HabitNotificationAction.categoryIdentifier,
            actions: [done, snooze],
            intentIdentifiers: [],
            options: []
        )
        UNUserNotificationCenter.current().setNotificationCategories([category])
    }

    static func requestPermission() async -> Bool {
        let options: UNAuthorizationOptions = [.alert, .sound, .badge]
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options: options)) ?? false
    }

    static func schedule(
        for habits: [Habit],
        completions: [HabitCompletion] = [],
        from startDate: Date = .now
    ) async -> ScheduleResult {
        schedulingGeneration += 1
        let generation = schedulingGeneration
        let center = UNUserNotificationCenter.current()
        let existingRequests = await center.pendingNotificationRequests()
        guard generation == schedulingGeneration else {
            return ScheduleResult(failedCount: 0)
        }
        let nonHabitRequestCount = removeExistingHabitRequests(
            from: existingRequests,
            center: center
        )
        let calendar = Calendar.current
        removeSnoozeRequests(
            of: Set(completions.filter { $0.isOn(startDate, calendar: calendar) }.map { $0.habitID.uuidString.lowercased() }),
            from: existingRequests,
            center: center
        )
        await removeDeliveredReminders(of: completions, center: center, calendar: calendar)
        let requests = requests(
            for: habits,
            completions: completions,
            startDate: startDate,
            calendar: calendar
        )
        let availableSlots = max(0, 64 - nonHabitRequestCount)
        let candidates = prioritized(requests, limit: availableSlots)
        if candidates.count < requests.count {
            logger.warning("\(requests.count - candidates.count) Erinnerungen passen nicht unter die Grenze von 64")
        }
        let failedCount = await add(
            candidates[...],
            to: center,
            generation: generation
        )
        guard generation == schedulingGeneration else {
            return ScheduleResult(failedCount: failedCount)
        }
        return ScheduleResult(failedCount: failedCount)
    }

    /// iOS merkt sich höchstens 64 Mitteilungen. Wiederkehrende
    /// (`distantFuture`) gehen vor, weil sie ohne App-Start weiterlaufen; von
    /// den einzelnen bleiben die nächsten.
    static func prioritized(
        _ requests: [(date: Date, request: UNNotificationRequest)],
        limit: Int
    ) -> [(date: Date, request: UNNotificationRequest)] {
        let recurring = requests.filter { $0.date == .distantFuture }
        let single = requests.filter { $0.date != .distantFuture }.sorted { $0.date < $1.date }
        return Array((recurring + single).prefix(limit))
    }

    /// Schon angezeigte Erinnerungen verschwinden, sobald die Gewohnheit für den
    /// Tag der Erinnerung abgehakt ist, egal wo (App, Uhr, Health-Automatik).
    private static func removeDeliveredReminders(
        of completions: [HabitCompletion],
        center: UNUserNotificationCenter,
        calendar: Calendar
    ) async {
        let delivered = await center.deliveredNotifications().map {
            DeliveredReminder(
                identifier: $0.request.identifier,
                habitID: $0.request.content.userInfo[HabitNotificationAction.habitIDKey] as? String,
                date: $0.date
            )
        }
        let obsolete = deliveredToRemove(delivered, completions: completions, calendar: calendar)
        if !obsolete.isEmpty { center.removeDeliveredNotifications(withIdentifiers: obsolete) }
    }

    struct DeliveredReminder {
        let identifier: String
        let habitID: String?
        let date: Date
    }

    /// Welche angezeigten Erinnerungen zu einer an ihrem Tag schon abgehakten
    /// Gewohnheit gehören.
    nonisolated static func deliveredToRemove(
        _ delivered: [DeliveredReminder], completions: [HabitCompletion], calendar: Calendar = .current,
        defaults: UserDefaults = .standard
    ) -> [String] {
        let daysByHabit = Dictionary(grouping: completions) { $0.habitID.uuidString.lowercased() }
            .mapValues { $0.map { $0.calendarDay(in: calendar) } }
        return delivered.compactMap { reminder in
            guard let habitID = reminder.habitID.map({ HabitMergeAliases.current($0, in: defaults) }),
                  let days = daysByHabit[habitID],
                  days.contains(where: { calendar.isDate($0, inSameDayAs: reminder.date) }) else { return nil }
            return reminder.identifier
        }
    }

    /// Eine "In 10 Minuten"-Erinnerung gilt nicht mehr, wenn die Gewohnheit heute schon erledigt ist.
    private static func removeSnoozeRequests(
        of doneHabitIDs: Set<String>,
        from requests: [UNNotificationRequest],
        center: UNUserNotificationCenter
    ) {
        let prefix = HabitNotificationAction.snoozePrefix
        let obsolete = requests.map(\.identifier).filter {
            $0.hasPrefix(prefix) && doneHabitIDs.contains(HabitMergeAliases.current(String($0.dropFirst(prefix.count))))
        }
        if !obsolete.isEmpty { center.removePendingNotificationRequests(withIdentifiers: obsolete) }
    }

    private static func removeExistingHabitRequests(
        from requests: [UNNotificationRequest],
        center: UNUserNotificationCenter
    ) -> Int {
        let habitRequestIDs = requests.map(\.identifier).filter { $0.hasPrefix("habit-") }
        center.removePendingNotificationRequests(withIdentifiers: habitRequestIDs)
        return requests.count - habitRequestIDs.count
    }

    private static func requests(
        for habits: [Habit],
        completions: [HabitCompletion],
        startDate: Date,
        calendar: Calendar
    ) -> [(date: Date, request: UNNotificationRequest)] {
        // Einmal gruppieren statt je Gewohnheit über alle Abschlüsse.
        let daysByHabit = Dictionary(grouping: completions, by: \.habitID)
            .mapValues { $0.map { $0.calendarDay(in: calendar) } }
        return habits
            .filter { !$0.isArchived }
            .flatMap { habit in
                let completionDays = daysByHabit[habit.id] ?? []
                return requests(
                    for: habit,
                    completionDays: completionDays,
                    startDate: startDate,
                    calendar: calendar
                )
            }
    }

    /// Tage, für die einzelne Erinnerungen vorausgeplant werden.
    private static let upcomingDays = 14
    private static let upcomingFlexibleReminders = 6

    static func requests(
        for habit: Habit,
        completionDays: [Date],
        startDate: Date,
        calendar: Calendar
    ) -> [(date: Date, request: UNNotificationRequest)] {
        guard habit.hasReminder else { return [] }
        let content = notificationContent(for: habit)
        // Wiederkehrende Erinnerungen kennen keine Pause: Läuft eine oder ist
        // eine geplant, gibt es einzelne Erinnerungen an den fälligen Tagen.
        if habit.hasFixedDays, habit.hasPause(from: startDate, calendar: calendar) {
            return pausedRequests(
                for: habit,
                content: content,
                completionDays: completionDays,
                startDate: startDate,
                calendar: calendar
            )
        }
        switch habit.recurrence {
        case .daily:
            if isDoneBeforeTodaysReminder(habit, completionDays: completionDays, startDate: startDate, calendar: calendar) {
                return oneOffRequests(for: habit, content: content, weekdays: nil, startDate: startDate, calendar: calendar)
            }
            let components = DateComponents(hour: habit.reminderHour, minute: habit.reminderMinute)
            return [(.distantFuture, UNNotificationRequest(
                identifier: "habit-\(habit.id.uuidString)-daily",
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
            ))]
        case .selectedDays:
            let weekdays = Set((1 ... 7).filter { habit.selectedWeekdaysMask & (1 << ($0 - 1)) != 0 })
            let todayWeekday = calendar.component(.weekday, from: startDate)
            if weekdays.contains(todayWeekday),
               isDoneBeforeTodaysReminder(habit, completionDays: completionDays, startDate: startDate, calendar: calendar) {
                return oneOffRequests(for: habit, content: content, weekdays: weekdays, startDate: startDate, calendar: calendar)
            }
            return weekdays.sorted().map { weekday in
                // Je Wochentag die eigene Uhrzeit, sonst die gemeinsame.
                let time = habit.time(for: weekday)
                let components = DateComponents(
                    hour: time.hour,
                    minute: time.minute,
                    weekday: weekday
                )
                return (.distantFuture, UNNotificationRequest(
                    identifier: "habit-\(habit.id.uuidString)-weekday-\(weekday)",
                    content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
                ))
            }
        case .monthDay:
            return monthDayRequests(
                for: habit,
                content: content,
                completionDays: completionDays,
                startDate: startDate,
                calendar: calendar
            )
        case .weekly, .monthly:
            return upcomingFlexibleRequests(
                for: habit,
                content: content,
                completionDays: completionDays,
                startDate: startDate,
                calendar: calendar
            )
        }
    }

    /// Heute schon erledigt, und die Uhrzeit der Erinnerung liegt noch vor uns:
    /// Eine wiederkehrende Erinnerung würde trotzdem noch einmal klingeln.
    private static func isDoneBeforeTodaysReminder(
        _ habit: Habit,
        completionDays: [Date],
        startDate: Date,
        calendar: Calendar
    ) -> Bool {
        guard completionDays.contains(where: { calendar.isDate($0, inSameDayAs: startDate) }),
              let fireDate = fireDate(for: habit, on: startDate, calendar: calendar) else { return false }
        return fireDate > startDate
    }

    /// Zeitpunkt der Erinnerung am Tag, mit der Uhrzeit dieses Wochentags.
    /// `bySettingHour` rechnet in der Zeitzone des Kalenders; an Tagen der
    /// Zeitumstellung bleibt die Uhrzeit dadurch gleich.
    static func fireDate(for habit: Habit, on day: Date, calendar: Calendar) -> Date? {
        let minutes = habit.reminderMinutes(on: day, calendar: calendar)
        return calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
    }

    /// Einzelne Erinnerungen für die kommenden Tage, ohne heute.
    private static func oneOffRequests(
        for habit: Habit,
        content: UNMutableNotificationContent,
        weekdays: Set<Int>?,
        startDate: Date,
        calendar: Calendar
    ) -> [(date: Date, request: UNNotificationRequest)] {
        (1 ... upcomingDays).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: startDate)),
                  weekdays?.contains(calendar.component(.weekday, from: day)) ?? true,
                  let fireDate = fireDate(for: habit, on: day, calendar: calendar) else { return nil }
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
            return (fireDate, UNNotificationRequest(
                identifier: "habit-\(habit.id.uuidString)-day-\(offset)",
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            ))
        }
    }

    /// Einzelne Erinnerungen für täglich, feste Wochentage und festen Monatstag,
    /// wenn eine Pause läuft oder geplant ist. Pausentage fallen weg
    /// (`Habit.isDue`); gesucht wird bis über ein Jahr voraus, damit nach einer
    /// langen Pause die ersten Erinnerungen auch ohne App-Start bereitliegen.
    private static func pausedRequests(
        for habit: Habit,
        content: UNMutableNotificationContent,
        completionDays: [Date],
        startDate: Date,
        calendar: Calendar
    ) -> [(date: Date, request: UNNotificationRequest)] {
        let limit = habit.recurrence == .monthDay ? upcomingMonthDayReminders : upcomingDays
        let doneToday = completionDays.contains { calendar.isDate($0, inSameDayAs: startDate) }
        let today = calendar.startOfDay(for: startDate)
        var result: [(date: Date, request: UNNotificationRequest)] = []
        for offset in 0 ..< 400 where result.count < limit {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  !(offset == 0 && doneToday),
                  habit.isDue(on: day, calendar: calendar),
                  let fireDate = fireDate(for: habit, on: day, calendar: calendar),
                  fireDate > startDate else { continue }
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
            result.append((fireDate, UNNotificationRequest(
                identifier: "habit-\(habit.id.uuidString)-pause-\(result.count)",
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            )))
        }
        return result
    }

    /// Wie viele Termine eines festen Monatstags einzeln vorausgeplant werden.
    private static let upcomingMonthDayReminders = 4

    /// Fester Tag im Monat. Tag 1 bis 28 gibt es in jedem Monat: eine
    /// wiederkehrende Erinnerung reicht. Tag 29 bis 31 und der letzte Tag fallen
    /// je nach Monat anders; dafür gibt es einzelne Erinnerungen für die nächsten
    /// Termine (ebenso, wenn heute schon erledigt ist).
    private static func monthDayRequests(
        for habit: Habit,
        content: UNMutableNotificationContent,
        completionDays: [Date],
        startDate: Date,
        calendar: Calendar
    ) -> [(date: Date, request: UNNotificationRequest)] {
        let doneToday = completionDays.contains { calendar.isDate($0, inSameDayAs: startDate) }
        if (1 ... 28).contains(habit.monthDay), !doneToday {
            let components = DateComponents(day: habit.monthDay, hour: habit.reminderHour, minute: habit.reminderMinute)
            return [(.distantFuture, UNNotificationRequest(
                identifier: "habit-\(habit.id.uuidString)-month",
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
            ))]
        }
        var result: [(date: Date, request: UNNotificationRequest)] = []
        let today = calendar.startOfDay(for: startDate)
        for offset in 0 ..< 400 where result.count < upcomingMonthDayReminders {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  !(offset == 0 && doneToday),
                  habit.isDue(on: day, calendar: calendar),
                  let fireDate = fireDate(for: habit, on: day, calendar: calendar),
                  fireDate > startDate else { continue }
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
            result.append((fireDate, UNNotificationRequest(
                identifier: "habit-\(habit.id.uuidString)-month-\(result.count)",
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            )))
        }
        return result
    }

    /// Die nächsten Erinnerungen einer Gewohnheit mit Häufigkeit pro Woche oder
    /// Monat. Mehrere liegen im Voraus bereit, damit sie auch ohne App-Start kommen.
    private static func upcomingFlexibleRequests(
        for habit: Habit,
        content: UNMutableNotificationContent,
        completionDays: [Date],
        startDate: Date,
        calendar: Calendar
    ) -> [(date: Date, request: UNNotificationRequest)] {
        var result: [(date: Date, request: UNNotificationRequest)] = []
        for offset in 0 ..< 370 where result.count < upcomingFlexibleReminders {
            guard let day = calendar.date(
                byAdding: .day,
                value: offset,
                to: calendar.startOfDay(for: startDate)
            ),
                shouldSchedule(
                    habit: habit,
                    on: day,
                    from: startDate,
                    calendar: calendar,
                    completionDays: completionDays
                ),
                let fireDate = calendar.date(
                    bySettingHour: habit.reminderHour,
                    minute: habit.reminderMinute,
                    second: 0,
                    of: day
                ),
                fireDate > startDate else { continue }

            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
            result.append((fireDate, UNNotificationRequest(
                identifier: "habit-\(habit.id.uuidString)-next-\(result.count)",
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            )))
        }
        return result
    }

    private static func add(
        _ candidates: ArraySlice<(date: Date, request: UNNotificationRequest)>,
        to center: UNUserNotificationCenter,
        generation: Int
    ) async -> Int {
        var failedCount = 0
        for candidate in candidates {
            guard generation == schedulingGeneration else { return failedCount }
            do {
                try await center.add(candidate.request)
            } catch {
                failedCount += 1
                logger.error(
                    "Notification konnte nicht geplant werden: \(error.localizedDescription, privacy: .public)"
                )
            }
        }
        return failedCount
    }

    private static func notificationContent(for habit: Habit) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "Gewohnheit fällig"
        content.body = habit.name
        content.sound = .default
        content.categoryIdentifier = HabitNotificationAction.categoryIdentifier
        content.userInfo = [HabitNotificationAction.habitIDKey: habit.id.uuidString]
        return content
    }

    /// Verteilt Wochen-/Monatsziele gleichmäßig über den Zeitraum, statt an
    /// jedem einzelnen Tag dieselbe Erinnerung zu senden.
    static func shouldSchedule(
        habit: Habit,
        on day: Date,
        from startDate: Date,
        calendar: Calendar,
        completionDays: [Date]
    ) -> Bool {
        guard habit.isDue(on: day, calendar: calendar, completionDays: completionDays) else { return false }
        guard habit.recurrence == .weekly || habit.recurrence == .monthly else { return true }

        let component: Calendar.Component = habit.recurrence == .weekly ? .weekOfYear : .month
        guard let interval = calendar.dateInterval(of: component, for: day),
              let periodEnd = calendar.date(byAdding: component, value: 1, to: interval.start),
              let dayCount = calendar.dateComponents([.day], from: interval.start, to: periodEnd).day,
              dayCount > 0 else { return false }

        let completed = Set(
            completionDays
                .filter { $0 >= interval.start && $0 < periodEnd }
                .map { calendar.startOfDay(for: $0) }
        ).count
        // Bei teilweiser Pause ist das Ziel anteilig kleiner.
        let target = habit.periodTarget(on: day, calendar: calendar) ?? 0
        let remaining = max(0, target - completed)
        guard remaining > 0 else { return false }

        // Bereits vergangene Tage können nicht mehr benachrichtigt werden.
        // Die verfügbaren Tage beginnen deshalb beim Scheduling-Start oder am
        // Periodenanfang, je nachdem welcher Zeitpunkt später liegt. Pausentage
        // stehen nicht zur Wahl.
        let firstDay = max(calendar.startOfDay(for: startDate), interval.start)
        let firstIndex = calendar.dateComponents([.day], from: interval.start, to: firstDay).day ?? 0
        let dayIndex = calendar.dateComponents([.day], from: interval.start, to: calendar.startOfDay(for: day)).day ?? 0
        let availableIndices = (firstIndex ..< max(firstIndex, dayCount)).filter { index in
            guard let candidate = calendar.date(byAdding: .day, value: index, to: interval.start) else { return false }
            return !habit.isPaused(on: candidate, calendar: calendar)
        }
        let availableDayCount = availableIndices.count
        guard availableDayCount > 0 else { return false }

        let picks = min(remaining, availableDayCount)
        let scheduledIndices = (0 ..< picks).map { index in
            availableIndices[((index + 1) * availableDayCount) / (picks + 1)]
        }
        return scheduledIndices.contains(dayIndex)
    }
}
