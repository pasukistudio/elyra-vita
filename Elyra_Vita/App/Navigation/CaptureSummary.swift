import Foundation

// MARK: - CaptureSummary

/// Kurzer Stand je Schnellaktion im Blatt „Erfassen“ („1.250 von 2.500 ml“,
/// „80,6 kg“, „2 von 5 erledigt“). Reine Logik, damit sie ohne Oberfläche
/// testbar ist.
struct CaptureSummary: Equatable {
    var waterTotal: Int
    var waterGoal: Int
    var lastWeight: Double?
    var habitsDone: Int
    var habitsDue: Int
    /// Gibt es überhaupt eine aktive Gewohnheit? Sonst lädt die Kachel zum Anlegen ein.
    var hasHabits = true

    static func make(
        water: [WaterEntry],
        weights: [WeightEntry],
        habits: [Habit],
        completions: [HabitCompletion],
        on date: Date,
        waterGoal: Int,
        calendar: Calendar = .current
    ) -> CaptureSummary {
        let waterTotal = water
            .filter { calendar.isDate($0.date, inSameDayAs: date) }
            .reduce(0) { $0 + $1.amount }

        // Letzter Messwert bis zum Ende des gewählten Tages.
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date
        let lastWeight = weights
            .filter { $0.date < dayEnd }
            .max { $0.date < $1.date }?
            .weightKilograms

        let due = TodayAgenda.progressHabits(habits, completions: completions, on: date, calendar: calendar)
        let doneIDs = Set(
            completions
                .filter { calendar.isDate($0.day, inSameDayAs: date) }
                .map(\.habitID)
        )
        let done = due.filter { doneIDs.contains($0.id) }.count

        return CaptureSummary(
            waterTotal: waterTotal,
            waterGoal: waterGoal,
            lastWeight: lastWeight,
            habitsDone: done,
            habitsDue: due.count,
            hasHabits: habits.contains { !$0.isArchived }
        )
    }

    var waterDetail: String {
        "\(VitaFormat.number(waterTotal)) von \(VitaFormat.water(waterGoal))"
    }

    var weightDetail: String {
        guard let lastWeight else { return "Neuer Messwert" }
        return "Zuletzt \(VitaFormat.kilograms(lastWeight))"
    }

    var habitsDetail: String {
        guard hasHabits else { return "Noch keine angelegt" }
        guard habitsDue > 0 else { return "Nichts fällig" }
        return "\(habitsDone) von \(habitsDue) erledigt"
    }
}
