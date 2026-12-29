#if DEBUG
import Foundation
import SwiftData

/// Beispieldaten für Bildschirmfotos von Heute, Mahlzeiten und Verlauf. Nur mit
/// leerem Speicher im Arbeitsspeicher (`--uitest-in-memory`) und `--demo-today`;
/// in Release-Builds gibt es das nicht.
@MainActor
enum TodayDemo {
    static let launchArgument = "--demo-today"

    static func seedIfRequested(_ result: Result<ModelContainer, Error>) {
        guard AppModelContainer.usesInMemoryStore,
              ProcessInfo.processInfo.arguments.contains(launchArgument),
              case let .success(container) = result else { return }
        let context = container.mainContext
        let today = Calendar.current.startOfDay(for: .now)
        func date(_ offset: Int, minute: Int = 1) -> Date {
            let day = Calendar.current.date(byAdding: .day, value: offset, to: today) ?? today
            return day.addingTimeInterval(Double(minute) * 60)
        }
        func eat(_ name: String, _ meal: NutritionMealType, grams: Double, kcal: Double,
                 protein: Double, carbohydrates: Double, fat: Double, on day: Int) {
            context.insert(NutritionEntry(
                foodName: name, mealType: meal, amount: grams, unit: "g", calories: kcal, proteinGrams: protein,
                carbohydratesGrams: carbohydrates, fatGrams: fat, date: date(day)
            ))
        }
        eat("Haferflocken", .breakfast, grams: 60, kcal: 223, protein: 8, carbohydrates: 35, fat: 4, on: 0)
        eat("Joghurt", .breakfast, grams: 200, kcal: 126, protein: 7, carbohydrates: 9, fat: 7, on: 0)
        eat("Apfel", .snack, grams: 150, kcal: 78, protein: 0, carbohydrates: 17, fat: 0, on: 0)
        for day in 1 ... 6 {
            eat("Nudeln mit Gemüse", .lunch, grams: 400, kcal: Double(520 + day * 60), protein: 20, carbohydrates: 90, fat: 14, on: -day)
            eat("Käsebrot", .dinner, grams: 200, kcal: Double(980 - day * 70), protein: 28, carbohydrates: 60, fat: 30, on: -day)
            context.insert(WaterEntry(date: date(-day), amount: 1500 + day * 150))
        }
        for amount in [250, 500] { context.insert(WaterEntry(date: date(0), amount: amount)) }
        for (day, weight) in [(-13, 81.4), (-9, 81.0), (-5, 80.9), (-1, 80.6)] {
            context.insert(WeightEntry(date: date(day), weightKilograms: weight))
        }
        for (index, entry) in [
            ("Spazieren gehen", "figure.walk", "green"), ("Dehnen", "figure.flexibility", "pink"),
            ("Gemüse essen", "carrot.fill", "orange"), ("Lesen", "book.fill", "blue"),
            ("Früh aufstehen", "alarm.fill", "yellow"),
        ].enumerated() {
            let habit = Habit(name: entry.0, anchorDate: date(-30))
            habit.symbolName = entry.1
            habit.colorName = entry.2
            habit.sortOrder = index
            context.insert(habit)
            if index == 0 { context.insert(HabitCompletion(habitID: habit.id, day: today)) }
        }
        let list = TodoList(name: "Privat")
        list.createdAt = .now.addingTimeInterval(60)
        context.insert(list)
        let parcel = TodoTask(listID: list.id, title: "Paket abholen", dueDate: date(-2))
        parcel.colorName = "coral"
        context.insert(parcel)
        context.insert(TodoTask(listID: list.id, title: "Zahnarzt anrufen", dueDate: date(0)))
        try? context.save()
    }
}
#endif
