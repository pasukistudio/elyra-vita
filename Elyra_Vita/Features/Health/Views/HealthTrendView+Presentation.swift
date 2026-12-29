import Charts
import SwiftData
import SwiftUI

extension HealthTrendView {
    func deleteWaterEntry() {
        guard let deletingWaterEntry else { return }
        let removedID = deletingWaterEntry.id
        modelContext.delete(deletingWaterEntry)
        self.deletingWaterEntry = nil
        if saveLocalChanges(errorMessage: "Der Wassereintrag konnte nicht gelöscht werden.") {
            WaterHealthWriter.shared.scheduleRemove(id: removedID)
        }
    }

    func deleteWeightEntry() {
        guard let deletingWeightEntry else { return }
        let removedID = deletingWeightEntry.id
        modelContext.delete(deletingWeightEntry)
        self.deletingWeightEntry = nil
        if saveLocalChanges(errorMessage: "Der Gewichtseintrag konnte nicht gelöscht werden.") {
            WeightHealthWriter.shared.scheduleRemove(id: removedID)
        }
    }

    @discardableResult
    private func saveLocalChanges(errorMessage: String) -> Bool {
        PersistenceErrorReporter.save(modelContext, operation: "Eintrag löschen") { _ in
            self.errorMessage = errorMessage
        }
    }

    private var chartPoints: [HealthTrendPoint] {
        guard !points.isEmpty else { return [] }
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: points) {
            chartBucketStart(for: $0.date, calendar: calendar)
        }

        return grouped.keys.sorted().compactMap { bucketDate in
            guard let bucketPoints = grouped[bucketDate], !bucketPoints.isEmpty else { return nil }
            let value: Double
            if metric == .weight {
                value = bucketPoints.max { $0.date < $1.date }?.value ?? 0
            } else {
                value = bucketPoints.map(\.value).reduce(0, +) / Double(bucketPoints.count)
            }
            return HealthTrendPoint(date: bucketDate, value: value)
        }
    }

    private func chartBucketStart(for date: Date, calendar: Calendar) -> Date {
        switch selectedRange {
        case .week:
            return calendar.startOfDay(for: date)
        case .month:
            let start = calendar.startOfDay(for: rangeStart)
            let current = calendar.startOfDay(for: date)
            let dayOffset = calendar.dateComponents([.day], from: start, to: current).day ?? 0
            let bucketOffset = (dayOffset / 2) * 2
            return calendar.date(byAdding: .day, value: bucketOffset, to: start) ?? start
        case .threeMonths:
            return calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
        case .year:
            return calendar.dateInterval(of: .month, for: date)?.start ?? date
        }
    }

    private var chartAxisPoints: [HealthTrendPoint] {
        let maximumPoints = 7
        guard points.count > maximumPoints else { return points }
        let lastIndex = points.count - 1
        return (0 ..< maximumPoints).map { index in
            let position = Double(index) / Double(maximumPoints - 1)
            return points[Int((position * Double(lastIndex)).rounded())]
        }
    }

    private var chartLabelPoints: [HealthTrendPoint] {
        guard !dynamicTypeSize.isAccessibilitySize, chartAxisPoints.count > 2 else { return [] }
        return Array(chartAxisPoints.dropFirst().dropLast())
    }

    @ViewBuilder
    var trendChart: some View {
        if chartPoints.isEmpty && !isLoading {
            ContentUnavailableView(
                "Keine Daten",
                systemImage: "chart.xyaxis.line",
                description: Text("Für diesen Zeitraum wurden keine Werte gefunden.")
            )
            .frame(maxWidth: .infinity, minHeight: 190)
        } else if chartPoints.isEmpty {
            SwiftUI.ProgressView().frame(maxWidth: .infinity, minHeight: 190)
        } else if chartPoints.count == 1 {
            VStack(alignment: .leading, spacing: VitaSpacing.medium) {
                headline
                Text("In diesem Zeitraum gibt es erst einen Wert. Ab zwei Werten siehst du hier den Verlauf.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, VitaSpacing.small)
            .accessibilityElement(children: .combine)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                headline
                Chart {
                    ForEach(chartPoints) { point in
                        if metric != .weight {
                            // Fläche nur, wo die Achse bei 0 beginnt; beim Gewicht würde sie täuschen.
                            AreaMark(x: .value("Datum", point.date), y: .value(metric.unit, point.value))
                                .interpolationMethod(.monotone)
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: [metric.color.opacity(0.28), metric.color.opacity(0.02)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                        }
                        LineMark(x: .value("Datum", point.date), y: .value(metric.unit, point.value))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(metric.color)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        PointMark(x: .value("Datum", point.date), y: .value(metric.unit, point.value))
                            .foregroundStyle(metric.color)
                            .symbolSize(chartPoints.count > 20 ? 12 : 36)
                    }
                    if let selectedChartPoint {
                        RuleMark(x: .value("Datum", selectedChartPoint.date))
                            .foregroundStyle(.secondary.opacity(0.35))
                    }
                }
                .chartXSelection(value: $selectedChartDate)
                .chartXScale(domain: chartPoints[0].date ... chartPoints[chartPoints.count - 1].date)
                .chartYScale(domain: .automatic(includesZero: metric != .weight))
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 5)) {
                        AxisGridLine().foregroundStyle(.secondary.opacity(0.2))
                        AxisValueLabel()
                    }
                }
                .chartXAxis {
                    AxisMarks(values: chartAxisPoints.map(\.date)) { _ in
                        AxisGridLine().foregroundStyle(.secondary.opacity(0.2))
                    }
                }
                .chartPlotStyle { $0.padding(.bottom, dynamicTypeSize.isAccessibilitySize ? 44 : 22) }
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        if let plotFrame = proxy.plotFrame {
                            let frame = geometry[plotFrame]
                            if dynamicTypeSize.isAccessibilitySize {
                                // Nur Anfang und Ende, mehr überlappt bei dieser Schrift.
                                HStack {
                                    if let first = chartPoints.first { chartDateText(first.date) }
                                    Spacer(minLength: 0)
                                    if let last = chartPoints.last { chartDateText(last.date) }
                                }
                                .frame(width: frame.width)
                                .position(x: frame.midX, y: geometry.size.height - 22)
                            }
                            ForEach(chartLabelPoints) { point in
                                if let xPosition = proxy.position(forX: point.date) {
                                    chartDateText(point.date)
                                        .position(x: frame.minX + xPosition, y: geometry.size.height - 12)
                                }
                            }
                        }
                    }
                }
                .frame(height: dynamicTypeSize.isAccessibilitySize ? 340 : 230)
                .sensoryFeedback(.selection, trigger: selectedChartPoint?.id)
                .accessibilityLabel("\(metric.title), Liniendiagramm")
                .accessibilityValue(headlineText)
                Text(aggregationHint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
    }

    /// Der Punkt, der dem angetippten Datum am nächsten liegt.
    private var selectedChartPoint: HealthTrendPoint? {
        guard let selectedChartDate else { return nil }
        return chartPoints.min {
            abs($0.date.timeIntervalSince(selectedChartDate)) < abs($1.date.timeIntervalSince(selectedChartDate))
        }
    }

    private var headlineValue: Double? {
        if let selectedChartPoint { return selectedChartPoint.value }
        guard !chartPoints.isEmpty else { return nil }
        if metric == .weight { return chartPoints.last?.value }
        // Durchschnitt pro Tag über alle Tage seit dem ersten Eintrag im Zeitraum, nicht nur über Tage mit
        // Einträgen: ein Tag mit 1.000 ml und sechs leere Tage sind kein Schnitt von 1.000 ml.
        let calendar = Calendar.current
        guard let first = points.map(\.date).min() else { return nil }
        let start = calendar.startOfDay(for: first)
        let end = calendar.startOfDay(for: min(rangeEnd, Date()))
        let days = max(1, (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1)
        return points.map(\.value).reduce(0, +) / Double(days)
    }

    private var headlineCaption: String {
        if let selectedChartPoint {
            return selectedChartPoint.date.formatted(.dateTime.day().month(.wide).year())
        }
        // Ehrlich beschriften: gerechnet wird über alle Tage ab dem ersten Eintrag, leere Tage zählen mit.
        return metric == .weight ? "Letzte Messung im Zeitraum" : "Ø je Tag ab dem ersten Eintrag im Zeitraum"
    }

    private var headlineText: String {
        guard let headlineValue else { return "Keine Daten" }
        let digits = metric == .water || metric == .steps || metric.unit == "kcal" ? 0 : 1
        return VitaFormat.decimal(headlineValue, digits: digits) + " " + metric.unit + ", " + headlineCaption
    }

    /// Kopfwert als Zahl ohne Einheit („1.788“, „80,6“).
    private var headlineNumber: String {
        guard let headlineValue else { return "–" }
        let digits = metric == .water || metric == .steps || metric.unit == "kcal" ? 0 : 1
        return digits == 0 ? VitaFormat.number(headlineValue) : VitaFormat.decimal(headlineValue, digits: digits)
    }

    /// Kopfwert über dem Diagramm: Symbolkachel, Durchschnitt oder angetippter Wert.
    private var headline: some View {
        HStack(alignment: .top, spacing: VitaSpacing.medium) {
            VitaIconTile(systemImage: metric.systemImage, color: metric.color, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: VitaSpacing.xSmall) {
                        headlineNumberText
                        headlineUnitText
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        headlineNumberText
                        headlineUnitText
                    }
                }
                Text(headlineCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, VitaSpacing.xxSmall)
        .accessibilityHidden(true)
    }

    private var headlineNumberText: some View {
        Text(headlineNumber)
            .font(.vitaHero)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .contentTransition(.numericText())
            .animation(.smooth, value: headlineValue)
    }

    private var headlineUnitText: some View {
        Text(metric.unit)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
    }

    private func chartDateText(_ date: Date) -> some View {
        Text(chartDateLabel(for: date))
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize()
    }

    private func chartDateLabel(for date: Date) -> String {
        let components = Calendar.current.dateComponents([.day, .month], from: date)
        return String(format: "%02d.%02d", components.day ?? 0, components.month ?? 0)
    }

    private var aggregationHint: String {
        switch selectedRange {
        case .week:
            metric == .weight ? "Tageswerte · Gewicht: letzte Messung des Tages" : "Tageswerte"
        case .month:
            metric == .weight
                ? "2-Tages-Intervalle · Gewicht: letzte Messung des Intervalls"
                : "Durchschnitt je 2-Tages-Intervall"
        case .threeMonths:
            metric == .weight ? "Wochenwerte · Gewicht: letzte Messung der Woche" : "Durchschnitt je Woche"
        case .year:
            metric == .weight ? "Monatswerte · Gewicht: letzte Messung des Monats" : "Durchschnitt je Monat"
        }
    }
}
