import Foundation

// MARK: - Schritte und Schlaf

/// Rechnet Werte aus Apple Health zu Tageswerten für die Analyse. Reine
/// Funktionen, damit sie ohne HealthKit getestet werden können.
enum AnalysisHealth {
    /// Schritte je Tag vom Starttag bis heute, Tage ohne Schritte mit 0.
    /// Die Schlüssel der Sammelabfrage werden auf den Tagesbeginn gelegt.
    static func steps(
        _ values: [Date: Double],
        from start: Date,
        now: Date,
        calendar: Calendar = .current
    ) -> [AnalysisDay] {
        var totals: [Date: Double] = [:]
        for (date, value) in values {
            totals[calendar.startOfDay(for: date), default: 0] += value
        }
        return AnalysisCalculator.filledDays(totals, from: start, now: now, calendar: calendar)
    }

    /// Zeitraum der einen Schlaf-Abfrage: von der Nacht vor dem ersten Tag bis
    /// zum Ende des heutigen Schlaf-Fensters.
    static func sleepQueryInterval(from start: Date, now: Date, calendar: Calendar = .current) -> DateInterval {
        let first = HabitSleep.window(for: start, calendar: calendar)
        let last = HabitSleep.window(for: now, calendar: calendar)
        return DateInterval(start: first.start, end: max(first.start, last.end))
    }

    /// Schlafstunden je Tag vom Starttag bis heute. Die Nacht zählt zum Tag, an
    /// dem man aufwacht (Fenster 18 Uhr am Vortag bis 18 Uhr, wie bei den
    /// Gewohnheiten). Überlappende Einträge mehrerer Quellen zählen nur einmal.
    /// Tage ohne Schlaf haben 0.
    static func sleepHours(
        _ intervals: [DateInterval],
        from start: Date,
        now: Date,
        calendar: Calendar = .current
    ) -> [AnalysisDay] {
        let first = calendar.startOfDay(for: start)
        let today = calendar.startOfDay(for: now)

        // Jeden Eintrag nur den Fenstern zuordnen, die er berührt (meist eines),
        // statt für jeden Tag alle Einträge zu prüfen: bleibt auch bei „Alles“ schnell.
        var buckets: [Date: [DateInterval]] = [:]
        for interval in intervals where interval.duration > 0 {
            // Eine Uhrzeit am Kalendertag D liegt im Fenster von D oder D + 1.
            var day = max(calendar.startOfDay(for: interval.start), first)
            let lastCandidate = min(
                calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: interval.end)) ?? today,
                today
            )
            while day <= lastCandidate {
                let window = HabitSleep.window(for: day, calendar: calendar)
                if interval.start < window.end, interval.end > window.start {
                    buckets[day, default: []].append(interval)
                }
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
        }

        var hours: [Date: Double] = [:]
        for (day, dayIntervals) in buckets {
            hours[day] = HabitSleep.asleepHours(dayIntervals, within: HabitSleep.window(for: day, calendar: calendar))
        }
        return AnalysisCalculator.filledDays(hours, from: first, now: now, calendar: calendar)
    }
}

// MARK: - Zustand der Health-Karten

/// Welche Health-Kennzahl eine Karte zeigt.
enum AnalysisHealthKind: String, CaseIterable, Identifiable {
    case steps
    case sleep

    var id: String { rawValue }

    var title: String {
        switch self {
        case .steps: "Schritte"
        case .sleep: "Schlaf"
        }
    }

    /// Hinweis, wenn im Zeitraum nichts gelesen wurde. HealthKit verrät nicht,
    /// ob Lesen abgelehnt wurde; deshalb der Weg zur Einstellung.
    var emptyText: String {
        switch self {
        case .steps:
            "Keine Schritte in Apple Health für diesen Zeitraum. Fehlen sie, erlaube das Lesen in der Health-App unter „Teilen“ › „Apps“ › „Elyra Vita“."
        case .sleep:
            "Kein Schlaf in Apple Health für diesen Zeitraum. Schlaf zeichnen etwa die Apple Watch oder der Schlafplan auf. Fehlt er, erlaube das Lesen in der Health-App unter „Teilen“ › „Apps“ › „Elyra Vita“."
        }
    }
}

/// Was eine Health-Karte zeigt.
enum AnalysisHealthState: Equatable {
    /// Apple Health gibt es auf diesem Gerät nicht.
    case unavailable
    /// Noch nicht nach dem Leserecht gefragt: Knopf zum Verbinden.
    case notRequested
    /// Wird gelesen.
    case loading
    /// Gefragt, aber im Zeitraum keine Werte (oder Lesen abgelehnt).
    case empty
    /// Mindestens ein Tag mit Werten.
    case data

    /// `days` ist `nil`, solange noch gelesen wird.
    static func make(access: HealthReadAccess, days: [AnalysisDay]?) -> Self {
        switch access {
        case .unavailable: return .unavailable
        case .notRequested: return .notRequested
        case .requested:
            guard let days else { return .loading }
            return days.contains { $0.value > 0 } ? .data : .empty
        }
    }
}

// MARK: - Makroanteile

/// Eiweiß, Kohlenhydrate und Fett im Zeitraum: Schnitt je Tag mit Einträgen und
/// Anteil an der Energie aus den drei Makros (4/4/9 kcal je g).
struct AnalysisMacroShares: Equatable {
    let proteinGrams: Double
    let carbohydratesGrams: Double
    let fatGrams: Double
    let protein: Double
    let carbohydrates: Double
    let fat: Double

    struct Sample {
        let date: Date
        let protein: Double
        let carbohydrates: Double
        let fat: Double
    }

    /// `nil`, wenn im Zeitraum keine Makros eingetragen sind.
    static func make(
        _ samples: [Sample],
        from start: Date,
        now: Date,
        calendar: Calendar = .current
    ) -> Self? {
        let first = calendar.startOfDay(for: start)
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        var protein = 0.0
        var carbohydrates = 0.0
        var fat = 0.0
        var days = Set<Date>()
        for sample in samples where sample.date >= first && sample.date < end {
            let p = max(sample.protein, 0)
            let c = max(sample.carbohydrates, 0)
            let f = max(sample.fat, 0)
            guard p + c + f > 0 else { continue }
            protein += p
            carbohydrates += c
            fat += f
            days.insert(calendar.startOfDay(for: sample.date))
        }
        let energy = protein * 4 + carbohydrates * 4 + fat * 9
        guard energy > 0, !days.isEmpty else { return nil }
        let count = Double(days.count)
        return AnalysisMacroShares(
            proteinGrams: protein / count,
            carbohydratesGrams: carbohydrates / count,
            fatGrams: fat / count,
            protein: protein * 4 / energy,
            carbohydrates: carbohydrates * 4 / energy,
            fat: fat * 9 / energy
        )
    }
}
