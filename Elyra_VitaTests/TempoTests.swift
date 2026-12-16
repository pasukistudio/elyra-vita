@testable import Elyra_Vita
import Foundation
import XCTest

// MARK: - TempoTests

/// Schnellere Rechnungen müssen dasselbe liefern wie die bisherigen. Die
/// Messungen geben vorher und nachher aus, damit man den Gewinn sieht.
@MainActor
final class TempoTests: XCTestCase {
    // MARK: Gewohnheiten

    /// Zwei Jahre Abschlüsse für zwölf Gewohnheiten, mit Doppeln am selben Tag.
    private func habitHistory() -> (habits: [Habit], completions: [HabitCompletion], today: Date) {
        let calendar = Calendar.current
        let today = Date.now
        let habits = (0..<12).map { Habit(name: "Gewohnheit \($0)") }
        var completions: [HabitCompletion] = []
        for (offset, habit) in habits.enumerated() {
            for dayBack in 0..<730 where (dayBack + offset) % 3 != 0 {
                let day = calendar.date(byAdding: .day, value: -dayBack, to: today)!
                completions.append(HabitCompletion(habitID: habit.id, day: day))
                if dayBack % 50 == 0 {
                    completions.append(HabitCompletion(habitID: habit.id, day: day))
                }
            }
        }
        return (habits, completions, today)
    }

    func testCompletionIndexMatchesPerHabitFiltering() {
        let (habits, completions, today) = habitHistory()
        let index = HabitCompletionIndex(completions, day: today)

        for habit in habits {
            let old = Set(completions.filter { $0.habitID == habit.id }.map { Calendar.current.startOfDay(for: $0.day) })
            XCTAssertEqual(Set(index.days(for: habit.id)), old)
            XCTAssertEqual(index.days(for: habit.id).count, old.count, "keine Doppel")
            XCTAssertEqual(index.isDone(habit.id), HabitDayToggle.isDone(habit, on: today, completions: completions))
        }
        XCTAssertEqual(index.days(for: UUID()), [])
        XCTAssertFalse(index.isDone(UUID()))
    }

    func testCompletionIndexMeasurement() {
        let (habits, completions, today) = habitHistory()

        let clock = ContinuousClock()
        let before = clock.measure {
            // Bisher: je Karte das ganze Verzeichnis und eine lineare Suche.
            for habit in habits {
                let all = Dictionary(grouping: completions, by: \.habitID).mapValues { records in
                    Array(Set(records.map { Calendar.current.startOfDay(for: $0.day) }))
                }
                _ = all[habit.id]
                _ = completions.contains { $0.habitID == habit.id && Calendar.current.isDate($0.day, inSameDayAs: today) }
            }
        }
        let after = clock.measure {
            let index = HabitCompletionIndex(completions, day: today)
            for habit in habits {
                _ = index.days(for: habit.id)
                _ = index.isDone(habit.id)
            }
        }
        print("Messung Gewohnheiten (\(completions.count) Abschlüsse): vorher \(before), nachher \(after)")
        XCTAssertLessThan(after, before)
    }
}
