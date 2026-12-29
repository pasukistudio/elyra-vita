import Foundation
import SwiftData

extension AnalysisView {
    /// Apple Health; in Debug-Builds mit `--demo-analysis-health` Beispielwerte.
    static var defaultHealthReader: any AnalysisHealthReading {
        #if DEBUG
        if let demo = AnalysisHealthDemo.requestedReader { return demo }
        #endif
        return HealthKitService.shared
    }
}

#if DEBUG
/// Beispieldaten für Bildschirmfotos des Verlaufs: Schritte und Schlaf ohne
/// echte Health-Daten, dazu Mahlzeiten mit Makros. Mahlzeiten nur mit leerem
/// Speicher im Arbeitsspeicher (`--uitest-in-memory`). Mit
/// `--demo-analysis-health-empty` ist Health verbunden, aber ohne Werte.
/// In Release-Builds gibt es das nicht.
@MainActor
enum AnalysisHealthDemo {
    static let launchArgument = "--demo-analysis-health"
    static let emptyLaunchArgument = "--demo-analysis-health-empty"

    static var requestedReader: Reader? {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains(emptyLaunchArgument) { return Reader(hasData: false) }
        if arguments.contains(launchArgument) { return Reader(hasData: true) }
        return nil
    }

    static func seedIfRequested(_ result: Result<ModelContainer, Error>) {
        guard AppModelContainer.usesInMemoryStore, requestedReader != nil,
              case let .success(container) = result else { return }
        let context = container.mainContext
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        for offset in 0 ..< 21 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            let meals: [(String, NutritionMealType, Double, Double, Double, Double, Int)] = [
                ("Haferflocken mit Joghurt", .breakfast, 420, 18, 62, 10, 8),
                ("Linsensalat", .lunch, 610, 28, 70, 22, 13),
                ("Lachs mit Kartoffeln", .dinner, 690, 42, 55, 30, 19),
            ]
            for (name, type, kcal, protein, carbs, fat, hour) in meals {
                let date = calendar.date(byAdding: .hour, value: hour, to: day) ?? day
                guard date <= .now else { continue }
                context.insert(NutritionEntry(
                    foodName: name, mealType: type, amount: 1, unit: "Portion",
                    calories: kcal + Double(offset % 4) * 40,
                    proteinGrams: protein, carbohydratesGrams: carbs + Double(offset % 3) * 10, fatGrams: fat,
                    date: date
                ))
            }
            context.insert(WaterEntry(date: calendar.date(byAdding: .hour, value: 10, to: day) ?? day, amount: 1500 + (offset % 5) * 200))
        }
        try? context.save()
    }

    struct Reader: AnalysisHealthReading {
        let hasData: Bool

        func access(for kind: AnalysisHealthKind) async -> HealthReadAccess { .requested }
        func requestReadAccess(for kinds: Set<AnalysisHealthKind>) async throws {}

        func dailySteps(from start: Date, to end: Date) async throws -> [Date: Double] {
            guard hasData else { return [:] }
            let calendar = Calendar.current
            var values: [Date: Double] = [:]
            var day = calendar.startOfDay(for: start)
            var index = 0
            while day < end {
                values[day] = Double(4200 + (index * 2371) % 7400)
                index += 1
                day = calendar.date(byAdding: .day, value: 1, to: day) ?? end
            }
            return values
        }

        /// Jede Nacht etwa 23 bis 6:30 Uhr, dazu eine überlappende zweite Quelle.
        func asleepIntervals(from start: Date, to end: Date) async throws -> [DateInterval] {
            guard hasData else { return [] }
            let calendar = Calendar.current
            var intervals: [DateInterval] = []
            var day = calendar.startOfDay(for: start)
            var index = 0
            while day < end {
                let bedtime = day.addingTimeInterval(-3600 + Double(index % 3) * 1800)
                let wake = day.addingTimeInterval(6.5 * 3600 - Double(index % 4) * 1200)
                if wake <= .now {
                    intervals.append(DateInterval(start: bedtime, end: day.addingTimeInterval(3 * 3600)))
                    intervals.append(DateInterval(start: day.addingTimeInterval(2.5 * 3600), end: wake))
                }
                index += 1
                day = calendar.date(byAdding: .day, value: 1, to: day) ?? end
            }
            return intervals
        }
    }
}
#endif
