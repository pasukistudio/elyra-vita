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

    private func logbookValue(_ value: Double, fractionDigits: Int, unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: VitaSpacing.xxSmall) {
            Text(fractionDigits == 0 ? VitaFormat.number(value) : VitaFormat.decimal(value, digits: fractionDigits))
                .font(.body.weight(.semibold).monospacedDigit())
            Text(unit).foregroundStyle(.secondary)
        }
    }

    private func logbookDate(_ date: Date) -> some View {
        Text(date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute().locale(VitaFormat.locale))
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .monospacedDigit()
    }

    private func logbookRow(
        value: Double,
        fractionDigits: Int,
        unit: String,
        date: Date,
        onEdit: @escaping () -> Void,
        onDelete: @escaping () -> Void
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                logbookValue(value, fractionDigits: fractionDigits, unit: unit)
                Spacer(minLength: VitaSpacing.small)
                logbookDate(date)
            }
            VStack(alignment: .leading, spacing: 2) {
                logbookValue(value, fractionDigits: fractionDigits, unit: unit)
                logbookDate(date)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onEdit)
        .swipeActions {
            // Ohne Rolle: Sie nähme die Zeile schon vor der Rückfrage heraus, und die Liste stürzt ab.
            Button("Löschen", systemImage: "trash", action: onDelete)
                .tint(.red)
            Button("Bearbeiten", systemImage: "pencil", action: onEdit)
                .tint(Color(light: 0x56646A, dark: 0x56646A))
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Zum Bearbeiten tippen, zum Löschen nach links wischen")
    }
}
