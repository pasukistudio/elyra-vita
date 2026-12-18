import Foundation

// MARK: - Zeitraum

/// Der Zeitraum der Analyse-Seite.
enum AnalysisRange: String, CaseIterable, Identifiable {
    case week
    case month
    case quarter
    case all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .week: "7 Tage"
        case .month: "30 Tage"
        case .quarter: "90 Tage"
        case .all: "Alles"
        }
    }

    /// Untertitel der Kopfzeile.
    var subtitle: String {
        switch self {
        case .week: "Letzte 7 Tage"
        case .month: "Letzte 30 Tage"
        case .quarter: "Letzte 90 Tage"
        case .all: "Gesamter Verlauf"
        }
    }

    /// Anzahl Tage; `nil` bei „Alles“.
    var days: Int? {
        switch self {
        case .week: 7
        case .month: 30
        case .quarter: 90
        case .all: nil
        }
    }
}

// MARK: - Tageswert

struct AnalysisDay: Identifiable, Equatable {
    let day: Date
    let value: Double
    var id: Date { day }
}

// MARK: - Berechnung

/// Rechnet Einträge zu Tageswerten für die Diagramme zusammen. Reine Funktionen,
/// damit sie ohne Oberfläche getestet werden können.
enum AnalysisCalculator {
    /// Erster Tag des Zeitraums. Bei „Alles“ der Tag des frühesten Eintrags.
    static func startDay(
        for range: AnalysisRange,
        earliest: Date?,
        now: Date,
        calendar: Calendar = .current
    ) -> Date {
        let today = calendar.startOfDay(for: now)
        if let days = range.days {
            return calendar.date(byAdding: .day, value: -(days - 1), to: today) ?? today
        }
        guard let earliest else { return today }
        return min(calendar.startOfDay(for: earliest), today)
    }

    /// Summe je Tag, auch für Tage ohne Eintrag (Wert 0), vom Starttag bis heute.
    static func dailyTotals(
        _ samples: [(date: Date, value: Double)],
        range: AnalysisRange,
        now: Date,
        calendar: Calendar = .current
    ) -> [AnalysisDay] {
        let start = startDay(for: range, earliest: samples.map(\.date).min(), now: now, calendar: calendar)
        let today = calendar.startOfDay(for: now)
        var totals: [Date: Double] = [:]
        for sample in samples {
            let day = calendar.startOfDay(for: sample.date)
            guard day >= start, day <= today else { continue }
            totals[day, default: 0] += sample.value
        }
        return filledDays(totals, from: start, now: now, calendar: calendar)
    }

    /// Jeder Tag vom Starttag bis heute mit seinem Wert (Schlüssel: Tagesbeginn),
    /// fehlende Tage mit 0.
    static func filledDays(
        _ values: [Date: Double],
        from start: Date,
        now: Date,
        calendar: Calendar = .current
    ) -> [AnalysisDay] {
        let today = calendar.startOfDay(for: now)
        var result: [AnalysisDay] = []
        var day = calendar.startOfDay(for: start)
        while day <= today {
            result.append(AnalysisDay(day: day, value: values[day] ?? 0))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result
    }

    /// Durchschnitt über Tage mit mindestens einem Eintrag. Leere Tage zählen nicht mit,
    /// sonst wirkt ein vergessenes Eintragen wie Fasten.
    static func averageOfLoggedDays(_ days: [AnalysisDay]) -> Double? {
        let logged = days.filter { $0.value > 0 }
        guard !logged.isEmpty else { return nil }
        return logged.reduce(0) { $0 + $1.value } / Double(logged.count)
    }

    /// Letzter Gewichtswert je Tag im Zeitraum.
    static func weightSeries(
        _ samples: [(date: Date, value: Double)],
        range: AnalysisRange,
        now: Date,
        calendar: Calendar = .current
    ) -> [AnalysisDay] {
        let start = startDay(for: range, earliest: samples.map(\.date).min(), now: now, calendar: calendar)
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        var latest: [Date: (Date, Double)] = [:]
        for sample in samples where sample.date >= start && sample.date < end {
            let day = calendar.startOfDay(for: sample.date)
            if let current = latest[day], current.0 >= sample.date { continue }
            latest[day] = (sample.date, sample.value)
        }
        return latest.keys.sorted().map { AnalysisDay(day: $0, value: latest[$0]?.1 ?? 0) }
    }

    /// Änderung vom ersten zum letzten Wert; `nil` bei weniger als zwei Werten.
    static func change(_ series: [AnalysisDay]) -> Double? {
        guard let first = series.first, let last = series.last, series.count >= 2 else { return nil }
        return last.value - first.value
    }

    /// Anzahl Tage mit mindestens einem Eintrag.
    static func loggedDayCount(_ days: [AnalysisDay]) -> Int {
        days.filter { $0.value > 0 }.count
    }

    /// Ab so vielen Tagen werden Balken wochenweise zusammengefasst, sonst werden sie haarfein.
    static let weeklyThreshold = 45

    /// Wie eine Woche zu einem Balken wird.
    enum WeekMode {
        /// Schnitt an Tagen mit Einträgen (passt zur Zielmarke je Tag).
        case averageOfLoggedDays
        /// Summe der Woche.
        case sum
    }

    /// Fasst Tageswerte zu Wochen zusammen. Der Balken steht am Wochenanfang.
    static func weekly(
        _ days: [AnalysisDay],
        mode: WeekMode,
        calendar: Calendar = .current
    ) -> [AnalysisDay] {
        var buckets: [Date: [Double]] = [:]
        for day in days {
            let start = calendar.dateInterval(of: .weekOfYear, for: day.day)?.start ?? day.day
            buckets[start, default: []].append(day.value)
        }
        return buckets.keys.sorted().map { start in
            let values = buckets[start] ?? []
            switch mode {
            case .sum:
                return AnalysisDay(day: start, value: values.reduce(0, +))
            case .averageOfLoggedDays:
                let logged = values.filter { $0 > 0 }
                let average = logged.isEmpty ? 0 : logged.reduce(0, +) / Double(logged.count)
                return AnalysisDay(day: start, value: average)
            }
        }
    }
}
