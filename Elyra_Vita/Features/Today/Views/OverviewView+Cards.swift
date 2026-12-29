import SwiftData
import SwiftUI

// MARK: - Karten der Heute-Seite: Kalorien, Wasser, Gewicht

extension OverviewView {
    // MARK: Kalorien und Makros

    var calorieCard: some View {
        let remaining = calorieGoal - consumedCalories
        let progress = calorieGoal > 0 ? Double(consumedCalories) / Double(calorieGoal) : 0
        return VStack(alignment: .leading, spacing: VitaSpacing.large) {
            Button(action: onOpenMeals) {
                HStack(spacing: VitaSpacing.small) {
                    VitaSectionHeader(
                        title: "Essen",
                        detail: "Mahlzeiten",
                        systemImage: "fork.knife",
                        color: VitaPalette.calories
                    )
                    VitaChevron()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Zeigt alle Mahlzeiten des Tages")
            .accessibilityIdentifier("overview.meals")

            Button { onOpenHealthMetric(.calories) } label: {
                // Bei sehr großer Schrift stehen die Zahlen unter dem Ring statt daneben.
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: VitaSpacing.large))
                    : AnyLayout(HStackLayout(spacing: 20))
                layout {
                    CalorieRing(progress: progress, remaining: remaining)
                    VStack(alignment: .leading, spacing: VitaSpacing.medium) {
                        calorieStat("Gegessen", value: consumedCalories, systemImage: "fork.knife", color: VitaPalette.calories)
                        calorieStat("Ziel", value: calorieGoal, systemImage: "target", color: .secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .vitaZoomSource(id: HealthTrendMetric.calories, in: zoomNamespace)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Kalorien")
            .accessibilityValue(
                "\(VitaFormat.kcal(abs(remaining))) \(remaining >= 0 ? "übrig" : "über dem Ziel"), \(VitaFormat.number(consumedCalories)) von \(VitaFormat.number(calorieGoal)) gegessen"
            )
            .accessibilityHint("Verlauf anzeigen")
            .accessibilityAddTraits(.isButton)

            macroRow

            Button(action: onAddMeal) {
                Label("Mahlzeit erfassen", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.vitaProminent)
        }
        .vitaCard()
    }

    private func calorieStat(_ title: String, value: Int, systemImage: String, color: Color) -> some View {
        HStack(spacing: VitaSpacing.small) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(color)
                .frame(minWidth: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(VitaFormat.number(value))
                    .font(.vitaStat)
                    .contentTransition(.numericText(value: Double(value)))
                    .animation(.smooth, value: value)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Die Balken zeigen den Anteil an der gegessenen Energie, kein Ziel.
    private var macroRow: some View {
        let protein = nutritionTotal(\.proteinGrams) ?? 0
        let carbohydrates = nutritionTotal(\.carbohydratesGrams) ?? 0
        let fat = nutritionTotal(\.fatGrams) ?? 0
        let energy = max(protein * 4 + carbohydrates * 4 + fat * 9, 1)
        let items = {
            Group {
                macro(.protein, "Eiweiß", grams: protein, share: protein * 4 / energy, color: VitaPalette.protein)
                macro(.carbohydrates, "Kohlenh.", grams: carbohydrates, share: carbohydrates * 4 / energy, color: VitaPalette.carbohydrates)
                macro(.fat, "Fett", grams: fat, share: fat * 9 / energy, color: VitaPalette.fat)
            }
        }
        return VStack(alignment: .leading, spacing: VitaSpacing.xSmall) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 14) { items() }
                VStack(spacing: VitaSpacing.medium) { items() }
            }
            Text("Anteil an der gegessenen Energie")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func macro(_ metric: HealthTrendMetric, _ title: String, grams: Double, share: Double, color: Color) -> some View {
        Button { onOpenHealthMetric(metric) } label: {
            VitaMacroBar(title: title, value: grams, share: share, color: color)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .vitaZoomSource(id: metric, in: zoomNamespace)
        .accessibilityHint("Verlauf anzeigen")
    }

    // MARK: Wasser

    var waterCard: some View {
        VStack(alignment: .leading, spacing: VitaSpacing.medium) {
            Button(action: onOpenWaterTrend) {
                HStack(spacing: VitaSpacing.small) {
                    VitaSectionHeader(
                        title: "Wasser",
                        detail: "\(VitaFormat.number(consumedWater)) / \(VitaFormat.water(waterGoal))",
                        systemImage: TodayCard.water.systemImage,
                        color: VitaPalette.water
                    )
                    VitaChevron()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .vitaZoomSource(id: HealthTrendMetric.water, in: zoomNamespace)
            .accessibilityHint("Verlauf anzeigen")

            SwiftUI.ProgressView(value: waterGoal > 0 ? min(Double(consumedWater) / Double(waterGoal), 1) : 0)
                .tint(VitaPalette.water)
                .accessibilityHidden(true)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: min(waterChipWidth, 130)), spacing: VitaSpacing.small)], spacing: VitaSpacing.small) {
                ForEach(waterFavorites, id: \.self) { amount in
                    Button { onQuickWater(amount) } label: {
                        Text("+\(VitaFormat.number(amount))")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundStyle(VitaPalette.water.vitaReadable)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(VitaPalette.water.opacity(0.15), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(VitaFormat.water(amount)) Wasser hinzufügen")
                }
                Button(action: onOtherWater) {
                    Label("Andere", systemImage: "ellipsis")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Andere Wassermenge")
            }
        }
        .vitaCard()
    }

    // MARK: Gewicht

    var weightCard: some View {
        let upToSelectedDay = weightEntries.filter { $0.date < endOfSelectedDay }
        let latest = upToSelectedDay.first
        let recent = Array(upToSelectedDay.prefix(14).reversed())
        return HStack(spacing: VitaSpacing.medium) {
            Button {
                if latest == nil {
                    onAddWeight()
                } else {
                    onOpenHealthMetric(.weight)
                }
            } label: {
                HStack(spacing: VitaSpacing.medium) {
                    VStack(alignment: .leading, spacing: VitaSpacing.xxSmall) {
                        HStack(spacing: VitaSpacing.small) {
                            VitaIconTile(systemImage: TodayCard.weight.systemImage, color: VitaPalette.weight)
                            Text("Gewicht").font(.vitaCardTitle)
                        }
                        if let latest {
                            Text(VitaFormat.kilograms(latest.weightKilograms))
                                .font(.vitaValue)
                                .contentTransition(.numericText(value: latest.weightKilograms))
                            if let change = weightChange(in: recent) {
                                Label(change.text, systemImage: change.symbol)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                        } else {
                            Text("Noch keine Messung")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    if recent.count > 1, !dynamicTypeSize.isAccessibilitySize {
                        VitaSparkline(values: recent.map(\.weightKilograms), color: VitaPalette.weight)
                            .frame(width: 96, height: 56)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .vitaZoomSource(id: HealthTrendMetric.weight, in: zoomNamespace)

            Button(action: onAddWeight) {
                Image(systemName: "plus.circle.fill")
                    .font(.title)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(accentColor)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Gewicht erfassen")
        }
        .vitaCard()
    }

    /// Beginn des Folgetags: Messungen danach zählen für den gewählten Tag nicht.
    private var endOfSelectedDay: Date {
        let start = Calendar.current.startOfDay(for: selectedDate)
        return Calendar.current.date(byAdding: .day, value: 1, to: start) ?? selectedDate
    }

    /// Veränderung über die gezeigten Messungen (älteste bis neueste).
    private func weightChange(in entries: [WeightEntry]) -> (text: String, symbol: String)? {
        guard let first = entries.first, let last = entries.last, entries.count > 1 else { return nil }
        let change = last.weightKilograms - first.weightKilograms
        let days = Calendar.current.dateComponents(
            [.day],
            from: Calendar.current.startOfDay(for: first.date),
            to: Calendar.current.startOfDay(for: last.date)
        ).day ?? 0
        let span = days > 0 ? (days == 1 ? "seit gestern" : "in \(days) Tagen") : "zur letzten Messung"
        guard abs(change) >= 0.05 else { return ("unverändert \(span)", "arrow.right") }
        let value = VitaFormat.signed(change)
        return ("\(value) kg \(span)", change < 0 ? "arrow.down.right" : "arrow.up.right")
    }
}

// MARK: - CalorieRing

/// Großer Kalorienring mit den übrigen Kilokalorien in der Mitte.
struct CalorieRing: View {
    let progress: Double
    let remaining: Int
    @ScaledMetric(relativeTo: .title) private var size: CGFloat = 120
    @ScaledMetric(relativeTo: .title) private var lineWidth: CGFloat = 14

    var body: some View {
        let side = min(size, 180)
        let line = min(lineWidth, 20)
        ZStack {
            Circle().stroke(VitaPalette.calories.opacity(0.18), lineWidth: line)
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(VitaPalette.calories.gradient, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.smooth, value: progress)
            VStack(spacing: 0) {
                Text(VitaFormat.number(abs(remaining)))
                    .font(.title.weight(.bold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText(value: Double(remaining)))
                    .animation(.smooth, value: remaining)
                Text(remaining >= 0 ? "kcal übrig" : "kcal drüber")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, line + 4)
        }
        .frame(width: side, height: side)
    }
}
