import Charts
import PasukiUI
import SwiftData
import SwiftUI

// MARK: - AnalysisView

/// Verlauf auf einen Blick: Wasser, Kalorien, Gewicht und Gewohnheiten
/// für 7, 30, 90 Tage oder alles.
struct AnalysisView: View {
    let accentColor: Color
    let calorieGoal: Int
    let waterGoal: Int
    let onOpenMetric: (HealthTrendMetric) -> Void

    @Query private var waterEntries: [WaterEntry]
    @Query private var nutritionEntries: [NutritionEntry]
    @Query private var weightEntries: [WeightEntry]
    @Query private var completions: [HabitCompletion]

    @State private var range: AnalysisRange = .week

    private var now: Date { .now }

    private var water: [AnalysisDay] {
        AnalysisCalculator.dailyTotals(waterEntries.map { ($0.date, Double($0.amount)) }, range: range, now: now)
    }

    private var calories: [AnalysisDay] {
        AnalysisCalculator.dailyTotals(nutritionEntries.map { ($0.date, $0.calories) }, range: range, now: now)
    }

    private var weight: [AnalysisDay] {
        AnalysisCalculator.weightSeries(weightEntries.map { ($0.date, $0.weightKilograms) }, range: range, now: now)
    }

    private var habits: [AnalysisDay] {
        AnalysisCalculator.dailyTotals(completions.map { ($0.day, 1) }, range: range, now: now)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Zeitraum", selection: $range) {
                    ForEach(AnalysisRange.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                waterCard
                caloriesCard
                weightCard
                habitsCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 100)
        }
        .appBackground()
        .safeAreaInset(edge: .top, spacing: 0) {
            Text("Analyse")
                .font(.largeTitle.weight(.bold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 6)
                .background(Color(uiColor: .systemGroupedBackground))
        }
    }

    // MARK: - Karten

    private var waterCard: some View {
        Button { onOpenMetric(.water) } label: {
            card(
                title: "Wasser",
                symbol: "drop.fill",
                tint: VitaPalette.water,
                value: AnalysisCalculator.averageOfLoggedDays(water).map { "\(Int($0.rounded())) ml" },
                caption: "Schnitt pro Tag · Ziel \(waterGoal) ml"
            ) {
                barChart(water, tint: VitaPalette.water, goal: Double(waterGoal), unit: "ml")
            }
        }
        .buttonStyle(.plain)
    }

    private var caloriesCard: some View {
        Button { onOpenMetric(.calories) } label: {
            card(
                title: "Kalorien",
                symbol: "flame.fill",
                tint: VitaPalette.calories,
                value: AnalysisCalculator.averageOfLoggedDays(calories).map { "\(Int($0.rounded())) kcal" },
                caption: "Schnitt pro Tag · Ziel \(calorieGoal) kcal"
            ) {
                barChart(calories, tint: VitaPalette.calories, goal: Double(calorieGoal), unit: "kcal")
            }
        }
        .buttonStyle(.plain)
    }

    private var weightCard: some View {
        Button { onOpenMetric(.weight) } label: {
            card(
                title: "Gewicht",
                symbol: "scalemass.fill",
                tint: accentColor,
                value: weight.last.map { $0.value.formatted(.number.precision(.fractionLength(1))) + " kg" },
                caption: weightChangeText
            ) {
                if weight.count >= 2 {
                    Chart(weight) { point in
                        LineMark(x: .value("Tag", point.day, unit: .day), y: .value("kg", point.value))
                            .foregroundStyle(accentColor)
                            .interpolationMethod(.monotone)
                        PointMark(x: .value("Tag", point.day, unit: .day), y: .value("kg", point.value))
                            .foregroundStyle(accentColor)
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 4)) {
                            AxisValueLabel(format: .dateTime.day().month(.defaultDigits))
                        }
                    }
                    .frame(height: 150)
                } else {
                    emptyHint(weight.isEmpty ? "Noch kein Gewicht eingetragen." : "Ein weiterer Wert zeigt den Verlauf.")
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var habitsCard: some View {
        card(
            title: "Gewohnheiten",
            symbol: "checkmark.circle.fill",
            tint: VitaPalette.habits,
            value: "\(Int(habits.reduce(0) { $0 + $1.value })) erledigt",
            caption: "an \(AnalysisCalculator.loggedDayCount(habits)) von \(habits.count) Tagen"
        ) {
            barChart(habits, tint: VitaPalette.habits, goal: nil, unit: "")
        }
    }

    private var weightChangeText: String {
        guard let change = AnalysisCalculator.change(weight) else { return "Verlauf im Zeitraum" }
        let text = abs(change).formatted(.number.precision(.fractionLength(1)))
        if abs(change) < 0.05 { return "Unverändert im Zeitraum" }
        return (change < 0 ? "−" : "+") + text + " kg im Zeitraum"
    }

    // MARK: - Bausteine

    private func card(
        title: String,
        symbol: String,
        tint: Color,
        value: String?,
        caption: String,
        @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(title, systemImage: symbol)
                    .font(.headline)
                    .foregroundStyle(tint)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .opacity(title == "Gewohnheiten" ? 0 : 1)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(value ?? "–")
                    .font(.title2.weight(.bold))
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            content()
        }
        .vitaCard()
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func barChart(_ days: [AnalysisDay], tint: Color, goal: Double?, unit: String) -> some View {
        if days.allSatisfy({ $0.value == 0 }) {
            emptyHint("Noch keine Daten in diesem Zeitraum.")
        } else {
            Chart {
                ForEach(days) { point in
                    BarMark(x: .value("Tag", point.day, unit: .day), y: .value(unit, point.value))
                        .foregroundStyle(tint.gradient)
                }
                if let goal {
                    RuleMark(y: .value("Ziel", goal))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                        .foregroundStyle(.primary.opacity(0.7))
                        .annotation(position: .top, alignment: .leading, spacing: 2) {
                            Text("Ziel")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) {
                    AxisValueLabel(format: .dateTime.day().month(.defaultDigits))
                }
            }
            .frame(height: 150)
        }
    }

    private func emptyHint(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .center)
    }
}
