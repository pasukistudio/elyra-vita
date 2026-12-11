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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var hasNoData: Bool {
        waterEntries.isEmpty && nutritionEntries.isEmpty && weightEntries.isEmpty && completions.isEmpty
    }

    /// Lange Zeiträume werden wochenweise gezeichnet.
    private func isWeekly(_ days: [AnalysisDay]) -> Bool {
        days.count > AnalysisCalculator.weeklyThreshold
    }

    private func chartDays(_ days: [AnalysisDay], mode: AnalysisCalculator.WeekMode) -> [AnalysisDay] {
        isWeekly(days) ? AnalysisCalculator.weekly(days, mode: mode) : days
    }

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
                .environment(\.dynamicTypeSize, min(dynamicTypeSize, .xxxLarge))

                if hasNoData {
                    emptyCard
                } else {
                    waterCard
                    caloriesCard
                    weightCard
                    habitsCard
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .appBackground()
    }

    // MARK: - Karten

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Noch keine Daten", systemImage: "chart.bar.xaxis")
                .font(.headline)
            Text("Hier erscheint dein Verlauf, sobald du Einträge hast.")
                .font(.subheadline)
            Text("Trage Mahlzeiten, Wasser, Gewicht und Gewohnheiten auf der Seite Heute ein.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .vitaCard()
    }

    private var waterCard: some View {
        card(
            title: "Wasser",
            symbol: "drop.fill",
            tint: VitaPalette.water,
            value: AnalysisCalculator.averageOfLoggedDays(water).map { VitaFormat.water($0) },
            caption: "Schnitt an Tagen mit Einträgen · Ziel \(VitaFormat.water(waterGoal))",
            onOpen: { onOpenMetric(.water) }
        ) {
            AnalysisBarChart(
                title: "Wasser",
                days: chartDays(water, mode: .averageOfLoggedDays),
                tint: VitaPalette.water,
                goal: Double(waterGoal),
                unit: "ml",
                isWeekly: isWeekly(water)
            )
            weeklyNote(isWeekly(water), "Schnitt je Tag")
        }
    }

    private var caloriesCard: some View {
        card(
            title: "Kalorien",
            symbol: "flame.fill",
            tint: VitaPalette.calories,
            value: AnalysisCalculator.averageOfLoggedDays(calories).map { VitaFormat.kcal($0) },
            caption: "Schnitt an Tagen mit Einträgen · Ziel \(VitaFormat.kcal(calorieGoal))",
            onOpen: { onOpenMetric(.calories) }
        ) {
            AnalysisBarChart(
                title: "Kalorien",
                days: chartDays(calories, mode: .averageOfLoggedDays),
                tint: VitaPalette.calories,
                goal: Double(calorieGoal),
                unit: "kcal",
                isWeekly: isWeekly(calories)
            )
            weeklyNote(isWeekly(calories), "Schnitt je Tag")
        }
    }

    private var weightCard: some View {
        card(
            title: "Gewicht",
            symbol: "scalemass.fill",
            tint: VitaPalette.weight,
            value: weight.last.map { VitaFormat.kilograms($0.value) },
            caption: weightChangeText,
            onOpen: { onOpenMetric(.weight) }
        ) {
            if weight.count >= 2 {
                AnalysisWeightChart(points: weight, tint: VitaPalette.weight)
            } else {
                emptyHint(weightEntries.isEmpty
                    ? "Noch kein Gewicht eingetragen."
                    : weight.isEmpty ? "Im gewählten Zeitraum keine Messung." : "Ein weiterer Wert zeigt den Verlauf.")
            }
        }
    }

    private var habitsCard: some View {
        card(
            title: "Gewohnheiten",
            symbol: "checkmark.circle.fill",
            tint: VitaPalette.habits,
            value: "\(VitaFormat.number(habits.reduce(0) { $0 + $1.value })) Mal erledigt",
            caption: "Du hast an \(AnalysisCalculator.loggedDayCount(habits)) von \(habits.count) Tagen mindestens eine Gewohnheit erledigt.",
            onOpen: nil
        ) {
            AnalysisBarChart(
                title: "Gewohnheiten",
                days: chartDays(habits, mode: .sum),
                tint: VitaPalette.habits,
                goal: nil,
                unit: "",
                isWeekly: isWeekly(habits)
            )
            weeklyNote(isWeekly(habits), "erledigte Gewohnheiten je Woche")
        }
    }

    private var weightChangeText: String {
        guard let change = AnalysisCalculator.change(weight) else { return "Verlauf im Zeitraum" }
        let text = abs(change).formatted(.number.precision(.fractionLength(1)))
        if abs(change) < 0.05 { return "Unverändert im Zeitraum" }
        return (change < 0 ? "−" : "+") + text + " kg im Zeitraum"
    }

    // MARK: - Bausteine

    /// Kopf und Kopfwert öffnen den Verlauf; das Diagramm bleibt für Antippen und Ziehen frei.
    private func card(
        title: String,
        symbol: String,
        tint: Color,
        value: String?,
        caption: String,
        onOpen: (() -> Void)?,
        @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header(title: title, symbol: symbol, tint: tint, value: value, caption: caption, onOpen: onOpen)
            content()
        }
        .vitaCard()
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func header(
        title: String,
        symbol: String,
        tint: Color,
        value: String?,
        caption: String,
        onOpen: (() -> Void)?
    ) -> some View {
        let content = VStack(alignment: .leading, spacing: 10) {
            HStack {
                // Wie im Prototyp: Symbol in der Bereichsfarbe, Titel in Textfarbe.
                Label {
                    Text(title)
                } icon: {
                    Image(systemName: symbol).foregroundStyle(tint)
                }
                .font(.headline)
                Spacer()
                if onOpen != nil {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(value ?? "–")
                    .font(.title2.weight(.bold))
                    .minimumScaleFactor(0.6)
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())

        if let onOpen {
            Button(action: onOpen) { content }
                .buttonStyle(.plain)
                .accessibilityHint("Verlauf öffnen")
        } else {
            content
        }
    }

    @ViewBuilder
    private func weeklyNote(_ show: Bool, _ detail: String) -> some View {
        if show {
            Text("Ein Balken pro Woche · \(detail)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func emptyHint(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .center)
            .fixedSize(horizontal: false, vertical: true)
    }
}
