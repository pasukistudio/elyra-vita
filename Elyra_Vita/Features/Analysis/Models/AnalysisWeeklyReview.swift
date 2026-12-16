import Foundation

// MARK: - Wochenrückblick

/// Rückblick auf die letzten 7 Tage (heute eingeschlossen), nur aus vorhandenen
/// Einträgen berechnet. Jede Zeile nennt, worauf sie sich stützt; Kennzahlen ohne
/// Einträge in der Woche fallen weg statt eine 0 vorzutäuschen.
struct AnalysisWeeklyReview: Equatable {
    enum Kind: Equatable {
        case water
        case calories
        case weight
        case habits
    }

    struct Line: Equatable, Identifiable {
        let kind: Kind
        let text: String
        var id: String { text }
    }

    let lines: [Line]

    /// Anzahl Tage im Rückblick.
    static let dayCount = 7

    /// `nil`, wenn es in den letzten 7 Tagen gar keine Einträge gibt.
    static func make(
        water: [(date: Date, value: Double)],
        calories: [(date: Date, value: Double)],
        weight: [(date: Date, value: Double)],
        habitCompletions: [Date],
        waterGoal: Int,
        calorieGoal: Int,
        now: Date,
        calendar: Calendar = .current
    ) -> AnalysisWeeklyReview? {
        var lines: [Line] = []

        let waterDays = AnalysisCalculator.dailyTotals(water, range: .week, now: now, calendar: calendar)
        let waterLogged = AnalysisCalculator.loggedDayCount(waterDays)
        if waterLogged > 0 {
            let reached = waterGoal > 0 ? waterDays.filter { $0.value >= Double(waterGoal) }.count : 0
            // Tage vor dem allerersten Eintrag zählen nicht mit: Wer erst seit
            // Mittwoch einträgt, hat das Ziel nicht an „0 von 7“ Tagen verfehlt.
            let firstDay = water.map(\.date).min().map { calendar.startOfDay(for: $0) }
            let tracked = firstDay.map { first in waterDays.filter { $0.day >= first }.count } ?? dayCount
            let text = waterGoal > 0
                ? "Wasserziel an \(reached) von \(tracked) Tagen erreicht"
                : "An \(waterLogged) von \(tracked) Tagen Wasser eingetragen"
            lines.append(Line(kind: .water, text: text))
        }

        let calorieDays = AnalysisCalculator.dailyTotals(calories, range: .week, now: now, calendar: calendar)
        if let average = AnalysisCalculator.averageOfLoggedDays(calorieDays) {
            let logged = AnalysisCalculator.loggedDayCount(calorieDays)
            let dayText = logged == 1 ? "1 Tag" : "\(logged) Tagen"
            var text = "Im Schnitt \(VitaFormat.kcal(average)) an \(dayText) mit Einträgen"
            if calorieGoal > 0 {
                text += " (Ziel \(VitaFormat.kcal(calorieGoal)))"
            }
            lines.append(Line(kind: .calories, text: text))
        }

        let weightSeries = AnalysisCalculator.weightSeries(weight, range: .week, now: now, calendar: calendar)
        if let change = AnalysisCalculator.change(weightSeries) {
            let text: String
            if abs(change) < 0.05 {
                text = "Gewicht unverändert"
            } else {
                text = (change < 0 ? "−" : "+") + VitaFormat.kilograms(abs(change))
                    + " seit der ersten Messung der Woche"
            }
            lines.append(Line(kind: .weight, text: text))
        } else if let only = weightSeries.last {
            lines.append(Line(kind: .weight, text: "Eine Messung: \(VitaFormat.kilograms(only.value))"))
        }

        let habitDays = AnalysisCalculator.dailyTotals(
            habitCompletions.map { ($0, 1.0) }, range: .week, now: now, calendar: calendar
        )
        let habitTotal = Int(habitDays.reduce(0) { $0 + $1.value })
        if habitTotal > 0 {
            let activeDays = AnalysisCalculator.loggedDayCount(habitDays)
            lines.append(Line(
                kind: .habits,
                text: "\(habitTotal)-mal Gewohnheiten erledigt, an \(activeDays) von \(dayCount) Tagen"
            ))
        }

        return lines.isEmpty ? nil : AnalysisWeeklyReview(lines: lines)
    }
}
