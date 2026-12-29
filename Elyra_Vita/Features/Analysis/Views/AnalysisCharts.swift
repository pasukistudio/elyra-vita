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
    /// Nachkommastellen in Blase und VoiceOver (Schlaf: 7,5 Std.).
    var fractionDigits = 0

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
                    .clipShape(Capsule())
                    .opacity(selectedDay == nil || selectedDay?.id == point.id ? 1 : 0.4)
                    .accessibilityLabel(barLabel(point.day))
                    .accessibilityValue(valueText(point.value))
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
            if showsWeekdays {
                // Eine Woche: Wochentage wie im Prototyp („Sa So Mo …“).
                // Marken in der Tagesmitte, damit jede Beschriftung unter ihrem Balken steht.
                AxisMarks(values: days.map { $0.day.addingTimeInterval(12 * 3600) }) {
                    AxisValueLabel(format: .dateTime.weekday(.abbreviated).locale(VitaFormat.locale), anchor: .top)
                }
            } else if !dynamicTypeSize.isAccessibilitySize {
                AxisMarks(values: .automatic(desiredCount: 4)) {
                    AxisValueLabel(format: .dateTime.day().month(.defaultDigits))
                }
            }
        }
        .chartXScale(domain: xDomain)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) {
                AxisGridLine().foregroundStyle(.secondary.opacity(0.2))
                // Bei sehr großer Schrift fräßen die Achsenzahlen das halbe Diagramm;
                // die Werte stehen dann in der Blase beim Antippen.
                if !dynamicTypeSize.isAccessibilitySize {
                    AxisValueLabel()
                }
            }
        }
        .frame(height: dynamicTypeSize.isAccessibilitySize ? 240 : 150)
        .sensoryFeedback(.selection, trigger: selectedDay?.id)
        .accessibilityLabel("\(title), Balkendiagramm")
        .accessibilityValue(summary)
        if dynamicTypeSize.isAccessibilitySize {
            AnalysisEdgeDates(first: days.first?.day, last: days.last?.day)
        }
    }

    private var barUnit: Calendar.Component { isWeekly ? .weekOfYear : .day }

    /// Vom ersten bis zum Ende des letzten Balkens, damit auch der heutige
    /// Balken seine Beschriftung bekommt.
    private var xDomain: ClosedRange<Date> {
        let calendar = Calendar.current
        guard let first = days.first?.day, let last = days.last?.day else {
            return Date.now ... Date.now.addingTimeInterval(86400)
        }
        let end = calendar.date(byAdding: barUnit, value: 1, to: last) ?? last
        return first ... end
    }

    /// Bis zu sieben Tagesbalken bekommen Wochentage statt Datum, außer bei sehr großer Schrift.
    private var showsWeekdays: Bool {
        !isWeekly && days.count <= 7 && !dynamicTypeSize.isAccessibilitySize
    }

    /// VoiceOver je Balken: Datum statt „00 Uhr bis 00 Uhr“.
    private func barLabel(_ day: Date) -> String {
        let date = day.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(VitaFormat.locale))
        return isWeekly ? "Woche ab \(date)" : date
    }

    private func valueText(_ value: Double) -> String {
        let number = fractionDigits > 0 ? VitaFormat.decimal(value, digits: fractionDigits) : VitaFormat.number(value)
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
                            text: VitaFormat.kilograms(selectedPoint.value)
                        )
                    }
            }
        }
        .chartXSelection(value: $selectedDate)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis {
            if !dynamicTypeSize.isAccessibilitySize {
                AxisMarks(values: .automatic(desiredCount: 4)) {
                    AxisValueLabel(format: .dateTime.day().month(.defaultDigits))
                }
            }
        }
        .frame(height: dynamicTypeSize.isAccessibilitySize ? 240 : 150)
        .sensoryFeedback(.selection, trigger: selectedPoint?.id)
        .accessibilityLabel("Gewicht, Liniendiagramm")
        .accessibilityValue(summary)
        if dynamicTypeSize.isAccessibilitySize {
            AnalysisEdgeDates(first: points.first?.day, last: points.last?.day)
        }
    }

    private var summary: String {
        guard let first = points.first, let last = points.last else { return "Keine Daten" }
        return "\(points.count) Messungen, von \(VitaFormat.decimal(first.value)) auf \(VitaFormat.decimal(last.value)) Kilogramm"
    }
}

// MARK: - Erster und letzter Tag

/// Ersetzt bei sehr großer Schrift die Datumsachse, die dort nur „28…“ zeigt.
private struct AnalysisEdgeDates: View {
    let first: Date?
    let last: Date?

    var body: some View {
        HStack {
            if let first { text(first) }
            Spacer(minLength: VitaSpacing.small)
            if let last { text(last) }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.top, VitaSpacing.small)
        .accessibilityHidden(true)
    }

    private func text(_ day: Date) -> some View {
        Text(day, format: .dateTime.day().month(.defaultDigits).locale(VitaFormat.locale)).fixedSize()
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
