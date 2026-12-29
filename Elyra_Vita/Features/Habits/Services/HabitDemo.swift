#if DEBUG
import Foundation
import SwiftData

/// Beispieldaten für Bildschirmfotos der Seite Gewohnheiten: jede Gruppe ist
/// besetzt. Nur mit Speicher im Arbeitsspeicher (`--uitest-in-memory`) und
/// `--demo-habits`; in Release-Builds gibt es das nicht.
@MainActor
enum HabitDemo {
    static let launchArgument = "--demo-habits"

    static func seedIfRequested(_ result: Result<ModelContainer, Error>) {
        guard AppModelContainer.usesInMemoryStore,
              ProcessInfo.processInfo.arguments.contains(launchArgument),
              case let .success(container) = result else { return }
        let context = container.mainContext
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today }

        /// `done`: Tage vor heute mit Haken (0 = heute).
        func habit(
            _ name: String, _ symbol: String, _ color: String, _ recurrence: HabitRecurrence = .daily,
            hour: Int? = nil, done: [Int]
        ) -> Habit {
            let habit = Habit(name: name, recurrence: recurrence, anchorDate: day(-60))
            habit.symbolName = symbol
            habit.colorName = color
            habit.timePreset = hour == nil ? .noReminder : .custom
            if let hour { habit.reminderHour = hour }
            context.insert(habit)
            done.forEach { context.insert(HabitCompletion(habitID: habit.id, day: day(-$0))) }
            return habit
        }
        _ = habit("Spazieren gehen", "figure.walk", "green", hour: 12, done: Array(1 ... 6))
        _ = habit("Dehnen", "figure.flexibility", "pink", hour: 18, done: Array(2 ... 6))
        let steps = habit("Viel bewegen", "figure.run", "orange", done: [1, 2, 3])
        steps.autoMetricRaw = HabitAutoMetric.steps.rawValue
        steps.autoTarget = HabitAutoMetric.steps.defaultTarget
        _ = habit("Lesen", "book.fill", "blue", hour: 21, done: Array(0 ... 23))
        _ = habit("Früh aufstehen", "alarm.fill", "yellow", done: Array(0 ... 3))
        habit("Krafttraining", "dumbbell.fill", "indigo", .weekly, done: [0, 7, 8, 9]).targetCount = 3
        // Ziel schon erreicht, weiter abhakbar (montags noch offen).
        _ = habit("Fenster putzen", "sparkles", "teal", .weekly, done: [1])
        habit("Fotos sortieren", "camera.fill", "purple", .monthly, done: []).targetCount = 8
        // Nur morgen dran, heute also nicht.
        habit("Müll rausstellen", "trash.fill", "brown", .selectedDays, hour: 19, done: [6]).selectedWeekdaysMask =
            1 << (calendar.component(.weekday, from: day(1)) - 1)
        habit("Gitarre üben", "music.note", "teal", done: Array(4 ... 15)).addPause(HabitPause(start: day(-3), end: day(10)))
        try? context.save()
    }
}
#endif
