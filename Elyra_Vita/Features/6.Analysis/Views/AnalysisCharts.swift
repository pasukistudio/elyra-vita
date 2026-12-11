import Charts
import SwiftUI

// MARK: - Balkendiagramm

/// Tageswerte als Balken mit Zielmarke. Antippen oder Ziehen zeigt den Wert des Tages.
struct AnalysisBarChart: View {
    let title: String
    let days: [AnalysisDay]
    let tint: Color
    let goal: Double?
    let unit: String
    /// Jeder Balken ist eine Woche statt eines Tages.
    var isWeekly = false

    @State private var selectedDate: Date?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var selectedDay: AnalysisDay? {
        guard let selectedDate else { return nil }
        return days.min {
            abs($0.day.timeIntervalSince(selectedDate)) < abs($1.day.timeIntervalSince(selectedDate))
        }
    }

    var body: some View {
        Chart {
            ForEach(days) { point in
                BarMark(x: .value("Tag", point.day, unit: barUnit), y: .value(unit, point.value))
                    .foregroundStyle(tint.gradient)
                    .opacity(selectedDay == nil || selectedDay?.id == point.id ? 1 : 0.4)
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
            if let selectedDay {
                RuleMark(x: .value("Tag", selectedDay.day, unit: barUnit))
                    .foregroundStyle(.secondary.opacity(0.35))
                    .annotation(
                        position: .top,
                        spacing: 4,
                        overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
                    ) {
                        AnalysisSelectionBubble(date: selectedDay.day, text: valueText(selectedDay.value))
                    }
            }
        }
        .chartXSelection(value: $selectedDate)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: dynamicTypeSize.isAccessibilitySize ? 2 : 4)) {
                AxisValueLabel(format: .dateTime.day().month(.defaultDigits))
            }
        }
        .frame(height: dynamicTypeSize.isAccessibilitySize ? 240 : 150)
        .sensoryFeedback(.selection, trigger: selectedDay?.id)
        .accessibilityLabel("\(title), Balkendiagramm")
        .accessibilityValue(summary)
    }

    private var barUnit: Calendar.Component { isWeekly ? .weekOfYear : .day }

    private func valueText(_ value: Double) -> String {
        let number = Int(value.rounded()).formatted()
        return unit.isEmpty ? number : "\(number) \(unit)"
    }

    private var summary: String {
        let logged = days.filter { $0.value > 0 }
        guard !logged.isEmpty else { return "Keine Daten" }
        let average = logged.reduce(0) { $0 + $1.value } / Double(logged.count)
        let maximum = logged.map(\.value).max() ?? 0
        return "\(logged.count) \(isWeekly ? "Wochen" : "Tage") mit Daten, Schnitt \(valueText(average)), Höchstwert \(valueText(maximum))"
    }
}

// MARK: - Liniendiagramm Gewicht

/// Gewichtsverlauf als Linie. Antippen oder Ziehen zeigt die Messung.
struct AnalysisWeightChart: View {
    let points: [AnalysisDay]
    let tint: Color

    @State private var selectedDate: Date?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var selectedPoint: AnalysisDay? {
        guard let selectedDate else { return nil }
        return points.min {
            abs($0.day.timeIntervalSince(selectedDate)) < abs($1.day.timeIntervalSince(selectedDate))
        }
    }

    var body: some View {
        Chart {
            ForEach(points) { point in
                LineMark(x: .value("Tag", point.day, unit: .day), y: .value("kg", point.value))
                    .foregroundStyle(tint)
                    .interpolationMethod(.monotone)
                PointMark(x: .value("Tag", point.day, unit: .day), y: .value("kg", point.value))
                    .foregroundStyle(tint)
            }
            if let selectedPoint {
                RuleMark(x: .value("Tag", selectedPoint.day, unit: .day))
                    .foregroundStyle(.secondary.opacity(0.35))
                    .annotation(
                        position: .top,
                        spacing: 4,
                        overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
                    ) {
                        AnalysisSelectionBubble(
                            date: selectedPoint.day,
                            text: selectedPoint.value.formatted(.number.precision(.fractionLength(1))) + " kg"
                        )
                    }
            }
        }
        .chartXSelection(value: $selectedDate)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: dynamicTypeSize.isAccessibilitySize ? 2 : 4)) {
                AxisValueLabel(format: .dateTime.day().month(.defaultDigits))
            }
        }
        .frame(height: dynamicTypeSize.isAccessibilitySize ? 240 : 150)
        .sensoryFeedback(.selection, trigger: selectedPoint?.id)
        .accessibilityLabel("Gewicht, Liniendiagramm")
        .accessibilityValue(summary)
    }

    private var summary: String {
        guard let first = points.first, let last = points.last else { return "Keine Daten" }
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))
        return "\(points.count) Messungen, von \(first.value.formatted(format)) auf \(last.value.formatted(format)) Kilogramm"
    }
}

// MARK: - Wert-Blase

/// Kleine Blase über dem gewählten Tag.
struct AnalysisSelectionBubble: View {
    let date: Date
    let text: String

    var body: some View {
        VStack(spacing: 1) {
            Text(date, format: .dateTime.day().month(.abbreviated))
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(text)
                .font(.caption.weight(.semibold))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
