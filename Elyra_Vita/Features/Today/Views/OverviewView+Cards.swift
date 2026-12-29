import SwiftData
import SwiftUI

// MARK: - Karten der Heute-Seite: Essen, Wasser, Gewicht

extension OverviewView {
    // MARK: Essen

    /// Tiefe Karte in der Akzentfarbe: übrige Kalorien, ein Feld je Mahlzeit
    /// zum Eintragen. Die Nährwerte stehen auf der Seite Mahlzeiten.
    var foodCard: some View {
        let day = NutritionDiaryDay(entries: nutritionEntries, day: selectedDate)
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let progress = calorieGoal > 0 ? min(1, Double(day.calories) / Double(calorieGoal)) : 0
        return VStack(alignment: .leading, spacing: isLarge ? VitaSpacing.medium : 10) {
            if isLarge {
                foodSummary(day)
                // Bei sehr großer Schrift ersetzt ein Balken den Ring.
                calorieTrendButton(day) { calorieBar(progress).frame(height: 44) }
                VStack(alignment: .leading, spacing: VitaSpacing.medium) {
                    ForEach(NutritionDiaryDay.meals) { mealButton($0, day: day) }
                }
            } else {
                HStack(spacing: VitaSpacing.medium) {
                    foodSummary(day)
                    calorieTrendButton(day) { calorieRing(day, progress: progress) }
                }
                HStack(alignment: .top, spacing: 0) {
                    ForEach(NutritionDiaryDay.meals) { mealButton($0, day: day) }
                }
                // Die äußeren Felder stehen so näher am Kartenrand, die Namen haben Platz.
                .padding(.horizontal, -VitaSpacing.small)
            }
        }
        .foregroundStyle(.white)
        .vitaCard(background: accent.card)
    }

    private func foodSummary(_ day: NutritionDiaryDay) -> some View {
        let remaining = day.remainingCalories(goal: calorieGoal)
        return Button(action: unlessSwiping(onOpenMeals)) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: VitaSpacing.xSmall) {
                    Text("Essen").font(.vitaCardTitle)
                    VitaChevron(color: accent.secondaryText)
                }
                Text(VitaFormat.number(abs(remaining)))
                    .font(.vitaHero)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText(value: Double(remaining)))
                    .animation(.smooth, value: remaining)
                Text(remaining >= 0 ? "Kalorien übrig" : "Kalorien über dem Ziel")
                    .font(.body.weight(.medium))
                Text(dynamicTypeSize.isAccessibilitySize
                    ? "\(VitaFormat.number(day.calories)) von \(VitaFormat.number(calorieGoal)) gegessen"
                    : "Ziel \(VitaFormat.number(calorieGoal))")
                    .font(.subheadline)
                    .foregroundStyle(accent.secondaryText)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Essen")
        .accessibilityValue(
            "\(VitaFormat.number(abs(remaining))) Kalorien \(remaining >= 0 ? "übrig" : "über dem Ziel"), \(VitaFormat.number(day.calories)) von \(VitaFormat.number(calorieGoal)) gegessen"
        )
        .accessibilityHint("Zeigt alle Mahlzeiten des Tages")
        .accessibilityIdentifier("overview.meals")
    }

    private func calorieTrendButton(_ day: NutritionDiaryDay, @ViewBuilder label: () -> some View) -> some View {
        Button(action: unlessSwiping { onOpenHealthMetric(.calories) }) {
            label().contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .vitaZoomSource(id: HealthTrendMetric.calories, in: zoomNamespace)
        .accessibilityLabel("Kalorienverlauf")
        .accessibilityValue("\(VitaFormat.number(day.calories)) gegessen")
        .accessibilityHint("Verlauf anzeigen")
    }

    private func calorieRing(_ day: NutritionDiaryDay, progress: Double) -> some View {
        ZStack {
            VitaAccentRing(progress: progress)
            VStack(spacing: -1) {
                Text(VitaFormat.number(day.calories))
                    .font(.title3.bold())
                    .contentTransition(.numericText(value: Double(day.calories)))
                    .animation(.smooth, value: day.calories)
                Text("gegessen")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(accent.secondaryText)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 18)
        }
        .frame(width: 106, height: 106)
    }

    private func calorieBar(_ progress: Double) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.16))
                Capsule()
                    .fill(accent.ring)
                    .frame(width: progress > 0 ? max(14, geometry.size.width * progress) : 0)
            }
            .frame(height: 14)
            .frame(maxHeight: .infinity)
        }
        .animation(.smooth, value: progress)
    }

    private func mealButton(_ meal: NutritionMealType, day: NutritionDiaryDay) -> some View {
        let isLogged = !day.entries(for: meal).isEmpty
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let layout = isLarge
            ? AnyLayout(HStackLayout(spacing: 18))
            : AnyLayout(VStackLayout(spacing: VitaSpacing.small))
        return Button(action: unlessSwiping { onAddMeal(meal) }) {
            layout {
                VitaMealField(systemImage: meal.icon, isLogged: isLogged, side: 50)
                VStack(alignment: isLarge ? .leading : .center, spacing: 1) {
                    Text(meal.title).font(.caption.weight(.semibold))
                    Text(isLogged ? VitaFormat.kcal(day.calories(for: meal)) : "Eintragen")
                        .font(.caption)
                        .foregroundStyle(accent.secondaryText)
                        .contentTransition(.numericText())
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, alignment: isLarge ? .leading : .center)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isLogged
            ? "\(meal.title), \(VitaFormat.number(day.calories(for: meal))) Kalorien, mehr eintragen"
            : "\(meal.title) eintragen")
        .accessibilityIdentifier("overview.addMeal.\(meal.rawValue)")
    }

    // MARK: Wasser

    var waterCard: some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let amount = "\(VitaFormat.number(consumedWater)) von \(VitaFormat.water(waterGoal))"
        let bar = VitaSegmentBar(
            segments: 10,
            filled: waterGoal > 0 ? min(10, Double(consumedWater) / Double(waterGoal) * 10) : 0,
            tone: .water
        )
        return VStack(alignment: .leading, spacing: 10) {
            Button(action: unlessSwiping(onOpenWaterTrend)) {
                HStack(spacing: VitaSpacing.medium) {
                    VitaSymbolField(systemImage: TodayCard.water.systemImage, tone: .water)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: VitaSpacing.xSmall) {
                            Text("Wasser").font(.vitaCardTitle)
                            VitaChevron()
                        }
                        Text(amount)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(VitaPalette.quietText)
                            .contentTransition(.numericText(value: Double(consumedWater)))
                            .animation(.smooth, value: consumedWater)
                    }
                    .fixedSize(horizontal: !isLarge, vertical: false)
                    if isLarge {
                        Spacer(minLength: 0)
                    } else {
                        bar.padding(.leading, VitaSpacing.small)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .vitaZoomSource(id: HealthTrendMetric.water, in: zoomNamespace)
            .accessibilityLabel("Wasser")
            .accessibilityValue(amount)
            .accessibilityHint("Verlauf anzeigen")
            .accessibilityIdentifier("overview.water")

            if isLarge { bar }

            VitaWaterButtons(
                amounts: waterFavorites,
                onAdd: { amount in unlessSwiping { onQuickWater(amount) }() },
                onOther: unlessSwiping(onOtherWater)
            )
        }
        .vitaCard()
    }

    // MARK: Gewicht

    @ViewBuilder
    var weightCard: some View {
        let upToSelectedDay = weightEntries.filter { $0.date < endOfSelectedDay }
        let symbol = VitaSymbolField(systemImage: TodayCard.weight.systemImage, tone: .weight)
        Group {
            if let latest = upToSelectedDay.first {
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: VitaSpacing.medium))
                    : AnyLayout(HStackLayout(spacing: VitaSpacing.medium))
                layout {
                    Button(action: unlessSwiping { onOpenHealthMetric(.weight) }) {
                        HStack(spacing: VitaSpacing.medium) {
                            symbol
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: VitaSpacing.xSmall) {
                                    Text(VitaFormat.kilograms(latest.weightKilograms))
                                        .font(.vitaCardTitle)
                                        .contentTransition(.numericText(value: latest.weightKilograms))
                                    VitaChevron()
                                }
                                Group {
                                    Text("Gewicht \(VitaFormat.relativeDay(latest.date))")
                                    if let change = Self.weightChange(in: upToSelectedDay.reversed()) {
                                        Text(change)
                                    }
                                }
                                .font(.subheadline)
                                .foregroundStyle(VitaPalette.quietText)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .vitaZoomSource(id: HealthTrendMetric.weight, in: zoomNamespace)
                    .accessibilityHint("Verlauf anzeigen")

                    Button("Eintragen", action: unlessSwiping(onAddWeight))
                        .buttonStyle(.vitaTone(.weight))
                        .fixedSize()
                        .accessibilityLabel("Gewicht eintragen")
                }
            } else {
                HStack(spacing: VitaSpacing.medium) {
                    symbol
                    VitaEmptyRow(
                        message: "Noch kein Gewicht", actionTitle: "Eintragen", tone: .weight,
                        actionLabel: "Gewicht eintragen", action: unlessSwiping(onAddWeight)
                    )
                }
            }
        }
        .vitaCard()
    }

    /// Beginn des Folgetags: Messungen danach zählen für den gewählten Tag nicht.
    private var endOfSelectedDay: Date {
        let start = Calendar.current.startOfDay(for: selectedDate)
        return Calendar.current.date(byAdding: .day, value: 1, to: start) ?? selectedDate
    }

    /// Veränderung über die gezeigten Messungen (älteste bis neueste): „−0,8 kg in 12 Tagen“.
    static func weightChange(in entries: [WeightEntry], calendar: Calendar = .current) -> String? {
        guard let first = entries.first, let last = entries.last, entries.count > 1 else { return nil }
        let change = last.weightKilograms - first.weightKilograms
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: first.date),
            to: calendar.startOfDay(for: last.date)
        ).day ?? 0
        let span = days == 0 ? "am selben Tag" : days == 1 ? "in 1 Tag" : "in \(days) Tagen"
        guard abs(change) >= 0.05 else { return "Unverändert \(span)" }
        return "\(VitaFormat.signed(change)) kg \(span)"
    }
}

// MARK: - VitaWaterButtons

/// Schnellwahl fürs Wasser, auf Heute und im Wasser-Blatt: die eigenen Mengen
/// und auf Heute „Andere“. Bis fünf Knöpfe in einer Reihe, sonst mehrere; jede
/// füllt die Breite.
struct VitaWaterButtons: View {
    let amounts: [Int]
    let onAdd: (Int) -> Void
    var onOther: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// nil steht für „Andere“.
    private var items: [Int?] {
        amounts.map(Optional.some) + (onOther == nil ? [] : [nil])
    }

    /// Knöpfe je Reihe, so viele wie ohne abgeschnittenen Text nebeneinander passen.
    static func rowLength(count: Int, amounts: [Int], size: DynamicTypeSize) -> Int {
        if size.isAccessibilitySize { return 1 }
        // Große Schrift: höchstens drei, vier Knöpfe zu zweit untereinander.
        if size > .xLarge, count > 3 { return count == 4 ? 2 : 3 }
        // „1.000 ml“ braucht mehr Platz, als zu fünft bleibt.
        if count == 5, amounts.contains(where: { $0 >= 1000 }) { return 3 }
        return count <= 5 ? max(count, 1) : (count + 1) / 2
    }

    var body: some View {
        let length = Self.rowLength(count: items.count, amounts: amounts, size: dynamicTypeSize)
        VStack(spacing: VitaSpacing.small) {
            ForEach(Array(stride(from: 0, to: items.count, by: length)), id: \.self) { start in
                HStack(spacing: VitaSpacing.small) {
                    ForEach(items[start ..< min(start + length, items.count)], id: \.self) {
                        button($0, showsPlus: length < 5)
                    }
                }
            }
        }
        .buttonStyle(.vitaTone(.water, isWide: true))
    }

    @ViewBuilder
    private func button(_ amount: Int?, showsPlus: Bool) -> some View {
        if let amount {
            // Zu fünft in einer Reihe zählt der Platz für die Menge.
            Button((showsPlus ? "+ " : "") + VitaFormat.water(amount)) { onAdd(amount) }
                .accessibilityLabel("\(VitaFormat.number(amount)) Milliliter Wasser hinzufügen")
        } else if let onOther {
            Button("Andere", action: onOther)
                .accessibilityLabel("Andere Wassermenge")
        }
    }
}
