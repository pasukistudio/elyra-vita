import SwiftData
import SwiftUI

// MARK: - HabitDayToggle

/// Hakt eine Gewohnheit für einen Tag ab oder nimmt den Haken zurück. Heute
/// und das Blatt aus „Erfassen“ verwenden dieselbe Regel.
@MainActor
enum HabitDayToggle {
    /// Ist die Gewohnheit an diesem Tag abgehakt?
    static func isDone(_ habit: Habit, on day: Date, completions: [HabitCompletion],
                       calendar: Calendar = .current) -> Bool {
        completions.contains { $0.habitID == habit.id && calendar.isDate($0.day, inSameDayAs: day) }
    }

    /// Wechselt den Haken. Ein Zurücknehmen merkt sich die Gewohnheit, damit
    /// die Health-Automatik sie nicht gleich wieder abhakt.
    static func toggle(_ habit: Habit, on day: Date, completions: [HabitCompletion], in context: ModelContext) {
        let matching = completions.filter {
            $0.habitID == habit.id && Calendar.current.isDate($0.day, inSameDayAs: day)
        }
        withAnimation(.snappy) {
            if matching.isEmpty {
                context.insert(HabitCompletion(habitID: habit.id, day: day))
            } else {
                matching.forEach(context.delete)
                habit.noteManualUncheck(on: day)
            }
        }
        PersistenceErrorReporter.save(context, operation: "Habit-Abschluss ändern")
        // Sonst käme die Erinnerung für eine schon abgehakte Gewohnheit trotzdem.
        Task { await HabitAutoCheckService.shared.reschedule(context) }
    }
}
