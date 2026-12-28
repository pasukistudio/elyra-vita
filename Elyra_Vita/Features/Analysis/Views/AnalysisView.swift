import Charts
import PasukiUI
import SwiftData
import SwiftUI

// MARK: - AnalysisView

/// Verlauf auf einen Blick: Wochenrückblick, Wasser, Kalorien mit Makroanteilen,
/// Gewicht, Gewohnheiten sowie Schritte und Schlaf aus Apple Health für 7, 30,
/// 90 Tage oder alles.
struct AnalysisView: View {
    @Environment(\.elyraAccentColor) private var accentColor
    let calorieGoal: Int
    let waterGoal: Int
    /// Für den Zoom-Übergang von der Karte in den Verlauf.
    var zoomNamespace: Namespace.ID?
    /// Öffnet den Verlauf; der gewählte Zeitraum geht mit.
    let onOpenMetric: (HealthTrendMetric, AnalysisRange) -> Void

    @Query private var waterEntries: [WaterEntry]
    @Query private var nutritionEntries: [NutritionEntry]
    @Query private var weightEntries: [WeightEntry]
    @Query private var completions: [HabitCompletion]

    @State var range: AnalysisRange = .week

    // Apple Health (siehe AnalysisView+Health)
    @AppStorage("health.introShown") var healthIntroShown = false
    @State var healthAccess: [AnalysisHealthKind: HealthReadAccess] = [:]
    @State var healthSteps: [AnalysisDay]?
    @State var healthSleep: [AnalysisDay]?
    @State var isRequestingHealth = false
    /// Austauschbar für Vorschauen und Bildschirmfotos.
    var healthReader: any AnalysisHealthReading = AnalysisView.defaultHealthReader

    private var hasNoData: Bool {
        waterEntries.isEmpty && nutritionEntries.isEmpty && weightEntries.isEmpty && completions.isEmpty
    }

    /// Lange Zeiträume werden wochenweise gezeichnet.
    func isWeekly(_ days: [AnalysisDay]) -> Bool {
        days.count > AnalysisCalculator.weeklyThreshold
    }

    func chartDays(_ days: [AnalysisDay], mode: AnalysisCalculator.WeekMode) -> [AnalysisDay] {
        isWeekly(days) ? AnalysisCalculator.weekly(days, mode: mode) : days
    }

    private var now: Date { .now }

    /// Erster Tag des gewählten Zeitraums; bei „Alles“ der Tag des frühesten Eintrags.
    var analysisStartDay: Date {
        let earliest = [
            waterEntries.map(\.date).min(),
            nutritionEntries.map(\.date).min(),
            weightEntries.map(\.date).min(),
            completions.map { $0.calendarDay() }.min(),
        ].compactMap { $0 }.min()
        return AnalysisCalculator.startDay(for: range, earliest: earliest, now: now)
    }

    private var macroShares: AnalysisMacroShares? {
        AnalysisMacroShares.make(
            nutritionEntries.map {
                .init(date: $0.date, protein: $0.proteinGrams, carbohydrates: $0.carbohydratesGrams, fat: $0.fatGrams)
            },
            from: analysisStartDay,
            now: now
        )
    }

    private var waterSamples: [(date: Date, value: Double)] {
        waterEntries.map { ($0.date, Double($0.amount)) }
    }

    private var calorieSamples: [(date: Date, value: Double)] {
        nutritionEntries.map { ($0.date, $0.calories) }
    }

    private var weightSamples: [(date: Date, value: Double)] {
        weightEntries.map { ($0.date, $0.weightKilograms) }
    }

    private var water: [AnalysisDay] {
        AnalysisCalculator.dailyTotals(waterSamples, range: range, now: now)
    }

    private var calories: [AnalysisDay] {
        AnalysisCalculator.dailyTotals(calorieSamples, range: range, now: now)
    }

    private var weight: [AnalysisDay] {
        AnalysisCalculator.weightSeries(weightSamples, range: range, now: now)
    }

    private var habits: [AnalysisDay] {
        AnalysisCalculator.dailyTotals(completions.map { ($0.calendarDay(), 1) }, range: range, now: now)
    }

    private var weeklyReview: AnalysisWeeklyReview? {
        AnalysisWeeklyReview.make(
            water: waterSamples,
            calories: calorieSamples,
            weight: weightSamples,
            habitCompletions: completions.map { $0.calendarDay() },
            waterGoal: waterGoal,
            calorieGoal: calorieGoal,
            now: now
        )
    }

    var body: some View {
        Group {
            if hasNoData {
                VitaEmptyState(
                    title: "Noch kein Verlauf",
                    systemImage: "chart.bar.xaxis",
                    message: "Trage Mahlzeiten, Wasser, Gewicht oder Gewohnheiten ein. Hier siehst du dann, wie sich deine Woche entwickelt.",
                    tint: accentColor
                ) {
                    EmptyView()
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: VitaSpacing.cards) {
                        rangePicker
                        if let weeklyReview {
                            reviewCard(weeklyReview)
                        }
                        waterCard
                        caloriesCard
                        weightCard
                        habitsCard
                        healthCards
                    }
                    .padding(.horizontal, VitaSpacing.page)
                    .padding(.top, VitaSpacing.belowHeader)
                    .padding(.bottom, VitaSpacing.xLarge)
                    .animation(.smooth, value: range)
                }
            }
        }
        .vitaPageBackground()
        .navigationTitle("Verlauf")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: healthLoadKey) { await loadHealth() }
    }

    // MARK: - Zeitraum

    /// Zeitraum als Chips; umbrechend statt abgeschnitten.
    private var rangePicker: some View {
        VitaFlowLayout(spacing: VitaSpacing.small) {
            ForEach(AnalysisRange.allCases) { option in
                Button {
                    withAnimation(.snappy) { range = option }
                } label: {
                    VitaChip(title: option.title, isSelected: range == option)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Zeitraum \(option.title)")
                .accessibilityAddTraits(range == option ? .isSelected : [])
                .accessibilityIdentifier("analysis.range.\(option.rawValue)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sensoryFeedback(.selection, trigger: range)
    }

    // MARK: - Karten

    private func reviewCard(_ review: AnalysisWeeklyReview) -> some View {
        VStack(alignment: .leading, spacing: VitaSpacing.medium) {
            VitaSectionHeader(
                title: "Wochenrückblick",
                detail: "Letzte 7 Tage",
                systemImage: "sparkles",
                color: VitaPalette.favorite
            )
            VStack(alignment: .leading, spacing: VitaSpacing.small) {
                ForEach(review.lines) { line in
                    Label {
                        Text(line.text)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: symbol(for: line.kind))
                            .foregroundStyle(color(for: line.kind))
                    }
                    .font(.subheadline)
                }
            }
        }
        .vitaCard()
        .accessibilityElement(children: .combine)
    }

    private func symbol(for kind: AnalysisWeeklyReview.Kind) -> String {
        switch kind {
        case .water: "drop.fill"
        case .calories: "flame.fill"
        case .weight: "scalemass.fill"
        case .habits: "checkmark.circle.fill"
        }
    }

    private func color(for kind: AnalysisWeeklyReview.Kind) -> Color {
        switch kind {
        case .water: VitaPalette.water
        case .calories: VitaPalette.calories
        case .weight: VitaPalette.weight
        case .habits: VitaPalette.habits
        }
    }

    private var waterCard: some View {
        card(
            title: "Wasser",
            symbol: "drop.fill",
            tint: VitaPalette.water,
            value: AnalysisCalculator.averageOfLoggedDays(water).map { VitaFormat.number($0) },
            unit: "ml Ø",
            caption: "Schnitt an Tagen mit Einträgen · Ziel \(VitaFormat.water(waterGoal))",
            metric: .water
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
            value: AnalysisCalculator.averageOfLoggedDays(calories).map { VitaFormat.number($0) },
            unit: "kcal Ø",
            caption: "Schnitt an Tagen mit Einträgen · Ziel \(VitaFormat.kcal(calorieGoal))",
            metric: .calories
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
            if let macroShares {
                macroRow(macroShares)
            }
        }
    }

    /// Anteil von Eiweiß, Kohlenhydraten und Fett an der Energie im Zeitraum.
    /// Die App kennt keine Makroziele, deshalb nur der Anteil, kein Ziel.
    private func macroRow(_ shares: AnalysisMacroShares) -> some View {
        let items = {
            Group {
                VitaMacroBar(title: "Eiweiß", value: shares.proteinGrams, share: shares.protein, color: VitaPalette.protein)
                VitaMacroBar(title: "Kohlenh.", value: shares.carbohydratesGrams, share: shares.carbohydrates, color: VitaPalette.carbohydrates)
                VitaMacroBar(title: "Fett", value: shares.fatGrams, share: shares.fat, color: VitaPalette.fat)
            }
        }
        return VStack(alignment: .leading, spacing: VitaSpacing.xSmall) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 14) { items() }
                VStack(spacing: VitaSpacing.medium) { items() }
            }
            Text("Makros: Schnitt je Tag mit Einträgen · Anteil an der Energie")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, VitaSpacing.xSmall)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("analysis.macros")
    }

    private var weightCard: some View {
        card(
            title: "Gewicht",
            symbol: "scalemass.fill",
            tint: VitaPalette.weight,
            value: weight.last.map { VitaFormat.decimal($0.value) },
            unit: "kg",
            caption: weightChangeText,
            metric: .weight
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
        let total = Int(habits.reduce(0) { $0 + $1.value })
        return card(
            title: "Gewohnheiten",
            symbol: "checkmark.circle.fill",
            tint: VitaPalette.habits,
            value: VitaFormat.number(total),
            unit: "Mal erledigt",
            caption: "An \(AnalysisCalculator.loggedDayCount(habits)) von \(habits.count) Tagen mindestens eine Gewohnheit erledigt",
            metric: nil
        ) {
            if completions.isEmpty {
                // Statt eines leeren Diagramms: sagen, wo es losgeht.
                Text("Noch keine Gewohnheit abgehakt. Neue legst du im Tab „Gewohnheiten“ an.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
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
    }

    private var weightChangeText: String {
        guard let change = AnalysisCalculator.change(weight) else {
            return weight.isEmpty ? "Keine Messung im Zeitraum" : "Letzte Messung im Zeitraum"
        }
        if abs(change) < 0.05 { return "Unverändert im Zeitraum" }
        return (change < 0 ? "−" : "+") + VitaFormat.kilograms(abs(change)) + " im Zeitraum"
    }

    // MARK: - Bausteine

    /// Kopf und Kopfwert öffnen den Verlauf; das Diagramm bleibt für Antippen und Ziehen frei.
    func card(
        title: String,
        symbol: String,
        tint: Color,
        value: String?,
        unit: String,
        caption: String,
        metric: HealthTrendMetric?,
        @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: VitaSpacing.medium) {
            header(title: title, symbol: symbol, tint: tint, value: value, unit: unit, caption: caption, metric: metric)
            content()
        }
        .vitaCard()
        .vitaZoomSource(id: metric ?? .water, in: metric == nil ? nil : zoomNamespace)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func header(
        title: String,
        symbol: String,
        tint: Color,
        value: String?,
        unit: String,
        caption: String,
        metric: HealthTrendMetric?
    ) -> some View {
        let content = VStack(alignment: .leading, spacing: VitaSpacing.small) {
            HStack(spacing: VitaSpacing.medium) {
                VitaIconTile(systemImage: symbol, color: tint)
                Text(title).font(.vitaCardTitle)
                Spacer(minLength: VitaSpacing.small)
                if metric != nil {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: VitaSpacing.xSmall) {
                        valueText(value)
                        unitText(value == nil ? "" : unit)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        valueText(value)
                        unitText(value == nil ? "" : unit)
                    }
                }
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())

        if let metric {
            Button { onOpenMetric(metric, range) } label: { content }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Verlauf öffnen")
                .accessibilityIdentifier("analysis.open.\(metric.rawValue)")
        } else {
            content
                .accessibilityElement(children: .combine)
        }
    }

    private func valueText(_ value: String?) -> some View {
        Text(value ?? "–")
            .font(.vitaHero)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .contentTransition(.numericText())
            .animation(.smooth, value: value)
    }

    private func unitText(_ unit: String) -> some View {
        Text(unit)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
    }

    @ViewBuilder
    func weeklyNote(_ show: Bool, _ detail: String) -> some View {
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
