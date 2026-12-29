import SwiftUI

// MARK: - HealthTrendRange

/// Zeiträume, die für alle Gesundheitstrends einheitlich angeboten werden.
enum HealthTrendRange: String, CaseIterable, Identifiable {
    case week
    case month
    case threeMonths
    case year

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .week: "7 Tage"
        case .month: "30 Tage"
        case .threeMonths: "90 Tage"
        case .year: "1 Jahr"
        }
    }

    /// Der Zeitraum, der zur Wahl im Verlauf passt („Alles“ → 1 Jahr).
    init(_ analysis: AnalysisRange) {
        switch analysis {
        case .week: self = .week
        case .month: self = .month
        case .quarter: self = .threeMonths
        case .all: self = .year
        }
    }

    var days: Int {
        switch self {
        case .week: 7
        case .month: 30
        case .threeMonths: 90
        case .year: 365
        }
    }
}

// MARK: - HealthTrendMetric

/// Einheitliche Beschreibung der aus der Übersicht öffnbaren Gesundheitswerte.
enum HealthTrendMetric: String, CaseIterable, Identifiable {
    case calories
    case steps
    case walkingRunningDistance
    case activeEnergy
    case basalEnergy
    case totalEnergy
    case protein
    case carbohydrates
    case fat
    case weight
    case water

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .calories: "Kalorien"
        case .steps: "Schritte"
        case .walkingRunningDistance: "Geh-/Laufdistanz"
        case .activeEnergy: "Aktiv verbrannt"
        case .basalEnergy: "Ruheenergie"
        case .totalEnergy: "Gesamtverbrauch"
        case .protein: "Eiweiß"
        case .carbohydrates: "Kohlenhydrate"
        case .fat: "Fett"
        case .weight: "Gewicht"
        case .water: "Wasser"
        }
    }

    var systemImage: String {
        switch self {
        case .calories: "fork.knife"
        case .steps: "shoeprints.fill"
        case .walkingRunningDistance: "mappin.and.ellipse"
        case .activeEnergy: "figure.run"
        case .basalEnergy: "figure.mind.and.body"
        case .totalEnergy: "bolt.fill"
        case .protein: "fish.fill"
        case .carbohydrates: "leaf.fill"
        case .fat: "drop.triangle.fill"
        case .weight: "scalemass"
        case .water: "drop.fill"
        }
    }

    var color: Color {
        switch self {
        case .calories: VitaPalette.calories
        case .steps: VitaPalette.steps
        case .walkingRunningDistance: VitaPalette.distance
        case .activeEnergy, .totalEnergy: VitaPalette.energy
        case .basalEnergy: .secondary
        case .protein: VitaPalette.protein
        case .carbohydrates: VitaPalette.carbohydrates
        case .fat: VitaPalette.fat
        case .weight: VitaTone.weight.solid
        case .water: VitaTone.water.solid
        }
    }

    var unit: String {
        switch self {
        case .calories: "kcal"
        case .steps: "Schritte"
        case .walkingRunningDistance: "km"
        case .activeEnergy, .basalEnergy, .totalEnergy: "kcal"
        case .protein, .carbohydrates, .fat: "g"
        case .weight: "kg"
        case .water: "ml"
        }
    }

    var usesHealthKit: Bool {
        switch self {
        case .calories, .weight, .water, .protein, .carbohydrates, .fat: false
        default: true
        }
    }
}

// MARK: - HealthTrendPoint

/// Ein darstellbarer Trendpunkt mit Datum und bereits normalisiertem Wert.
struct HealthTrendPoint: Identifiable, Sendable {
    let date: Date
    let value: Double

    var id: Date {
        date
    }
}

// MARK: - HealthTrendBuckets

/// Fasst Werte für das Diagramm zusammen: je Tag, 2 Tage, Woche oder Monat.
struct HealthTrendBuckets {
    let points: [HealthTrendPoint]
    /// Zeitraum, nach dem wirklich zusammengefasst wurde.
    let range: HealthTrendRange

    /// Ergäbe alles nur einen Punkt, etwa der erste Monat bei „1 Jahr“, bleibt es
    /// bei Tageswerten. `usesLatest`: letzter Wert statt Durchschnitt (Gewicht).
    init(
        points: [HealthTrendPoint], range: HealthTrendRange, rangeStart: Date, usesLatest: Bool,
        calendar: Calendar = .current
    ) {
        func buckets(_ range: HealthTrendRange) -> [HealthTrendPoint] {
            Dictionary(grouping: points) {
                Self.start(of: $0.date, range: range, rangeStart: rangeStart, calendar: calendar)
            }
            .map { date, values in
                let value = usesLatest
                    ? values.max { $0.date < $1.date }?.value ?? 0
                    : values.map(\.value).reduce(0, +) / Double(values.count)
                return HealthTrendPoint(date: date, value: value)
            }
            .sorted { $0.date < $1.date }
        }
        let grouped = buckets(range)
        let isSingle = grouped.count == 1
        self.points = isSingle ? buckets(.week) : grouped
        self.range = isSingle ? .week : range
    }

    private static func start(
        of date: Date, range: HealthTrendRange, rangeStart: Date, calendar: Calendar
    ) -> Date {
        switch range {
        case .week:
            return calendar.startOfDay(for: date)
        case .month:
            let start = calendar.startOfDay(for: rangeStart)
            let current = calendar.startOfDay(for: date)
            let offset = calendar.dateComponents([.day], from: start, to: current).day ?? 0
            return calendar.date(byAdding: .day, value: (offset / 2) * 2, to: start) ?? start
        case .threeMonths:
            return calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
        case .year:
            return calendar.dateInterval(of: .month, for: date)?.start ?? date
        }
    }
}
