import SwiftUI

extension HealthTrendView {
    @ViewBuilder
    var logbookContent: some View {
        switch metric {
        case .water:
            if waterLogEntries.isEmpty {
                emptyLogbookMessage
            } else {
                ForEach(waterLogEntries) { entry in
                    logbookRow(
                        value: Double(entry.amount),
                        fractionDigits: 0,
                        unit: "ml",
                        date: entry.date,
                        onEdit: { editingWaterEntry = entry },
                        onDelete: { deletingWaterEntry = entry }
                    )
                }
            }
        case .weight:
            if weightLogEntries.isEmpty {
                emptyLogbookMessage
            } else {
                ForEach(weightLogEntries) { entry in
                    logbookRow(
                        value: entry.weightKilograms,
                        fractionDigits: 1,
                        unit: "kg",
                        date: entry.date,
                        onEdit: { editingWeightEntry = entry },
                        onDelete: { deletingWeightEntry = entry }
                    )
                }
            }
        default:
            if points.isEmpty {
                emptyLogbookMessage
            } else {
                ForEach(points.reversed()) { point in
                    HStack {
                        Text(point.value, format: .number.precision(.fractionLength(metric == .water || metric == .steps || metric.unit == "kcal" ? 0 : 1)))
                            .font(.body.weight(.medium))
                        Text(metric.unit).foregroundStyle(.secondary)
                        Spacer()
                        Text(point.date, format: .dateTime.day().month().year())
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var emptyLogbookMessage: some View {
        Text("Für diesen Zeitraum gibt es noch keine Daten.")
            .foregroundStyle(.secondary)
    }

    private var waterLogEntries: [WaterEntry] {
        waterEntries
            .filter { $0.date >= rangeStart && $0.date < rangeEnd }
            .sorted { $0.date > $1.date }
    }

    private var weightLogEntries: [WeightEntry] {
        weightEntries
            .filter { $0.date >= rangeStart && $0.date < rangeEnd }
            .sorted { $0.date > $1.date }
    }

    private func logbookRow(
        value: Double,
        fractionDigits: Int,
        unit: String,
        date: Date,
        onEdit: @escaping () -> Void,
        onDelete: @escaping () -> Void
    ) -> some View {
        HStack {
            Text(value, format: .number.precision(.fractionLength(fractionDigits)))
                .font(.body.weight(.medium))
            Text(unit).foregroundStyle(.secondary)
            Spacer()
            Text(date, format: .dateTime.day().month().year().hour().minute())
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onEdit)
        .swipeActions {
            Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
            Button("Bearbeiten", systemImage: "pencil", action: onEdit)
                .tint(accentColor)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Zum Bearbeiten tippen, zum Löschen nach links wischen")
    }
}
