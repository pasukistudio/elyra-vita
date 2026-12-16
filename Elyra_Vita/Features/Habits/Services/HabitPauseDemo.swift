#if DEBUG
import Foundation
import SwiftData

/// Beispieldaten für Bildschirmfotos der Pausen: einige Gewohnheiten mit Serie,
/// eine davon im Urlaub pausiert, eine mit offener Pause. Nur mit leerem
/// Speicher im Arbeitsspeicher (`--uitest-in-memory`) und `--demo-habit-pause`;
/// in Release-Builds gibt es das nicht.
@MainActor
enum HabitPauseDemo {
    static let launchArgument = "--demo-habit-pause"

    static func seedIfRequested(_ result: Result<ModelContainer, Error>) {
        guard AppModelContainer.usesInMemoryStore,
              ProcessInfo.processInfo.arguments.contains(launchArgument),
              case let .success(container) = result else { return }
        let context = container.mainContext
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today }

        func habit(_ name: String, symbol: String, color: String, hour: Int, order: Int) -> Habit {
            let habit = Habit(name: name, anchorDate: day(-60))
            habit.symbolName = symbol
            habit.colorName = color
            habit.timePreset = .custom
            habit.reminderHour = hour
            habit.sortOrder = order
            context.insert(habit)
            return habit
        }
        let work = habit("Stunden schreiben", symbol: "pencil", color: "blue", hour: 15, order: 0)
        let read = habit("Lesen", symbol: "book.fill", color: "orange", hour: 21, order: 1)
        let walk = habit("Spazieren", symbol: "figure.walk", color: "green", hour: 12, order: 2)

        // Stunden schreiben: 12 Tage am Stück, seit 3 Tagen im Urlaub bis in drei Wochen.
        for offset in -15 ... -4 { context.insert(HabitCompletion(habitID: work.id, day: day(offset))) }
        work.addPause(HabitPause(start: day(-3), end: day(25)))
        // Lesen: läuft, heute noch offen.
        for offset in -6 ... -1 { context.insert(HabitCompletion(habitID: read.id, day: day(offset))) }
        // Spazieren: offene Pause seit gestern.
        for offset in -9 ... -2 { context.insert(HabitCompletion(habitID: walk.id, day: day(offset))) }
        walk.addPause(HabitPause(start: day(-1), end: nil))
        try? context.save()
    }
}
#endif
