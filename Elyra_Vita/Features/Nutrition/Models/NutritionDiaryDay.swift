import Foundation

// MARK: - NutritionDiaryDay

/// Ein Tag im Tagebuch: Einträge des Tages, nach Mahlzeit gruppiert, mit Summen.
///
/// Reine Berechnung ohne Ansicht, damit Summen je Mahlzeit testbar sind.
struct NutritionDiaryDay {
    /// Reihenfolge der Abschnitte im Tagebuch, wie der Tag verläuft.
    static let meals: [NutritionMealType] = [.breakfast, .lunch, .dinner, .snack]

    /// Einträge des Tages, je Mahlzeit die neuesten zuerst.
    let entries: [NutritionEntry]

    init(entries: [NutritionEntry], day: Date, calendar: Calendar = .current) {
        self.entries = entries
            .filter { calendar.isDate($0.date, inSameDayAs: day) }
            .sorted {
                let first = Self.meals.firstIndex(of: $0.mealType) ?? 0
                let second = Self.meals.firstIndex(of: $1.mealType) ?? 0
                if first != second {
                    return first < second
                }
                return $0.date > $1.date
            }
    }

    func entries(for meal: NutritionMealType) -> [NutritionEntry] {
        entries.filter { $0.mealType == meal }
    }

    /// Gerundete Kilokalorien einer Mahlzeit.
    func calories(for meal: NutritionMealType) -> Int {
        Int(entries(for: meal).reduce(0) { $0 + $1.calories }.rounded())
    }

    /// Gerundete Kilokalorien des ganzen Tages.
    var calories: Int {
        Int(entries.reduce(0) { $0 + $1.calories }.rounded())
    }

    /// Summe eines Nährwerts über den ganzen Tag.
    func total(_ keyPath: KeyPath<NutritionEntry, Double>) -> Double {
        entries.reduce(0) { $0 + $1[keyPath: keyPath] }
    }

    /// Übrige Kilokalorien bis zum Ziel; negativ, wenn das Ziel überschritten ist.
    func remainingCalories(goal: Int) -> Int {
        goal - calories
    }
}
