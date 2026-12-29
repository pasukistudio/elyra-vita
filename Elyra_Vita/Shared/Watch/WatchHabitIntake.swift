import Foundation
import OSLog
import SwiftData

/// Setzt oder löscht den Tagesabschluss einer Gewohnheit nach einer Nachricht
/// der Uhr und liefert die heute fälligen Gewohnheiten für die Uhr.
@MainActor
enum WatchHabitIntake {
    private static let logger = Logger.vita("WatchHabit")

    /// `true`, wenn die Gewohnheit existiert und der Zustand jetzt stimmt. Die
    /// Uhr darf noch die ID von vor dem Zusammenlegen kennen (`HabitMergeAliases`).
    @discardableResult
    static func apply(
        _ request: WatchHabitRequest,
        in context: ModelContext,
        calendar: Calendar = .current,
        defaults: UserDefaults = .standard
    ) -> Bool {
        guard let habit = try? HabitMergeAliases.habit(request.habitID, in: context, defaults: defaults),
              !habit.isArchived else { return false }

        let completions = (try? HabitCompletionStore.completions(of: habit.id, in: context)) ?? []
        let changed = HabitCompletionStore.setDone(
            request.isDone, habit: habit, day: request.day, completions: completions, in: context, calendar: calendar
        )
        // Schon abgehakt: nichts zu speichern.
        if request.isDone, !changed { return true }
        do {
            try context.save()
            return true
        } catch {
            context.rollback()
            logger.error("Gewohnheit von der Uhr nicht gespeichert: \(error.localizedDescription)")
            return false
        }
    }

    /// Dieselben Gewohnheiten, die auf dem iPhone für den Tagesfortschritt zählen
    /// (`TodayAgenda.progressHabits`): Wochen- und Monatsziele bleiben auf dem
    /// iPhone. `time` ist die Uhrzeit des heutigen Wochentags. Dazu der Plan für
    /// morgen, damit die Uhr nach Mitternacht nicht ohne Liste dasteht.
    static func todayState(
        in context: ModelContext,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> WatchHabitState {
        let start = calendar.startOfDay(for: now)
        let habits = (try? context.fetch(FetchDescriptor<Habit>())) ?? []
        let completions = (try? context.fetch(FetchDescriptor<HabitCompletion>())) ?? []
        var state = WatchHabitState(
            day: start,
            items: items(habits, completions: completions, on: now, calendar: calendar)
        )
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: start) {
            state.nextDay = tomorrow
            state.nextItems = items(habits, completions: completions, on: tomorrow, calendar: calendar)
        }
        return state
    }

    private static func items(
        _ habits: [Habit],
        completions: [HabitCompletion],
        on date: Date,
        calendar: Calendar
    ) -> [WatchHabitItem] {
        let doneIDs = Set(
            completions.filter { $0.isOn(date, calendar: calendar) }.map(\.habitID)
        )
        return TodayAgenda
            .progressHabits(habits, completions: completions, on: date, calendar: calendar)
            .map {
                WatchHabitItem(
                    id: $0.id,
                    name: $0.name,
                    isDone: doneIDs.contains($0.id),
                    time: $0.reminderTimeOrNil(on: date, calendar: calendar),
                    symbolName: $0.displaySymbol,
                    colorName: $0.colorName.isEmpty ? nil : $0.colorName,
                    minutes: $0.hasReminder ? $0.reminderMinutes(on: date, calendar: calendar) : nil
                )
            }
    }
}
