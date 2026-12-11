import Foundation
import OSLog
import SwiftData

/// Setzt oder löscht den Tagesabschluss einer Gewohnheit nach einer Nachricht
/// der Uhr und liefert die heute fälligen Gewohnheiten für die Uhr.
@MainActor
enum WatchHabitIntake {
    private static let logger = Logger(subsystem: "de.pasukistudio.elyra-vita", category: "WatchHabit")

    /// `true`, wenn die Gewohnheit existiert und der Zustand jetzt stimmt.
    @discardableResult
    static func apply(
        _ request: WatchHabitRequest,
        in context: ModelContext,
        calendar: Calendar = .current
    ) -> Bool {
        let habitID = request.habitID
        let habits = (try? context.fetch(FetchDescriptor<Habit>(predicate: #Predicate { $0.id == habitID }))) ?? []
        guard let habit = habits.first, !habit.isArchived else { return false }

        let completions = (try? context.fetch(
            FetchDescriptor<HabitCompletion>(predicate: #Predicate { $0.habitID == habitID })
        )) ?? []
        let matching = completions.filter { calendar.isDate($0.day, inSameDayAs: request.day) }

        if request.isDone {
            guard matching.isEmpty else { return true }
            context.insert(HabitCompletion(habitID: habitID, day: request.day))
        } else {
            matching.forEach(context.delete)
            // Von der Uhr zurückgenommen: Die Health-Automatik hakt heute nicht erneut ab.
            if !matching.isEmpty {
                habit.noteManualUncheck(on: request.day, calendar: calendar)
            }
        }
        do {
            try context.save()
            return true
        } catch {
            context.rollback()
            logger.error("Gewohnheit von der Uhr nicht gespeichert: \(error.localizedDescription)")
            return false
        }
    }

    /// Täglich fällige Gewohnheiten, die für heute gewählten Wochentage und ein
    /// fester Tag im Monat. Wochen- und Monatsziele bleiben auf dem iPhone.
    /// `time` ist die Uhrzeit des heutigen Wochentags.
    static func todayState(
        in context: ModelContext,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> WatchHabitState {
        let start = calendar.startOfDay(for: now)
        let habits = (try? context.fetch(FetchDescriptor<Habit>())) ?? []
        let completions = (try? context.fetch(FetchDescriptor<HabitCompletion>())) ?? []
        let doneIDs = Set(
            completions.filter { calendar.isDate($0.day, inSameDayAs: now) }.map(\.habitID)
        )
        let items = habits
            .filter { habit in
                guard !habit.isArchived else { return false }
                return habit.hasFixedDays && habit.isDue(on: now, calendar: calendar)
            }
            .sorted { $0.isBeforeByTime($1, on: now, calendar: calendar) }
            .map {
                WatchHabitItem(
                    id: $0.id,
                    name: $0.name,
                    isDone: doneIDs.contains($0.id),
                    time: $0.reminderTimeOrNil(on: now, calendar: calendar)
                )
            }
        return WatchHabitState(day: start, items: items)
    }
}
