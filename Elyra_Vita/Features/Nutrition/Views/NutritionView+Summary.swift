import SwiftUI

// MARK: - Tagesziel

extension NutritionView {
    /// Kompakte Tagesziel-Karte: Ring, übrige Kilokalorien und darunter die Makros.
    /// Tippen klappt die übrigen Nährwerte auf.
    func calorieSummary(_ day: NutritionDiaryDay) -> some View {
        let consumed = day.calories
        let remaining = day.remainingCalories(goal: calorieGoal)
        let progress = calorieGoal > 0 ? Double(consumed) / Double(calorieGoal) : 0
        return VStack(alignment: .leading, spacing: VitaSpacing.medium) {
            Button {
                withAnimation(.snappy) { showingNutrientDetails.toggle() }
            } label: {
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: VitaSpacing.medium))
                    : AnyLayout(HStackLayout(spacing: VitaSpacing.large))
                layout {
                    DiaryCalorieRing(progress: progress)
                    VStack(alignment: .leading, spacing: VitaSpacing.xxSmall) {
                        Text("\(VitaFormat.kcal(abs(remaining))) \(remaining >= 0 ? "übrig" : "über dem Ziel")")
                            .font(.title3.weight(.bold).monospacedDigit())
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .contentTransition(.numericText(value: Double(remaining)))
                            .animation(.smooth, value: remaining)
                        Text("\(VitaFormat.number(consumed)) von \(VitaFormat.kcal(calorieGoal))")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(VitaPalette.quietText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(showingNutrientDetails ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Tagesziel")
            .accessibilityValue(summaryAccessibilityValue(consumed: consumed, remaining: remaining))
            .accessibilityHint(showingNutrientDetails ? "Weitere Nährwerte ausblenden" : "Weitere Nährwerte anzeigen")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("nutrition.summary")

            macroRow(day)

            if showingNutrientDetails {
                nutrientDetails(day)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.vertical, VitaSpacing.xSmall)
    }

    private func summaryAccessibilityValue(consumed: Int, remaining: Int) -> String {
        let status = remaining >= 0 ? "übrig" : "über dem Ziel"
        return "\(VitaFormat.kcal(abs(remaining))) \(status), "
            + "\(VitaFormat.number(consumed)) von \(VitaFormat.kcal(calorieGoal)) gegessen"
    }

    /// Eiweiß, Kohlenhydrate und Fett ausgeschrieben, mit Farbpunkt. Ein Tipp zeigt den Verlauf.
    private func macroRow(_ day: NutritionDiaryDay) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: VitaSpacing.small))
            : AnyLayout(HStackLayout(spacing: VitaSpacing.small))
        return layout {
            macro(.protein, day.total(\.proteinGrams), color: VitaPalette.protein)
            macro(.carbohydrates, day.total(\.carbohydratesGrams), color: VitaPalette.carbohydrates)
            macro(.fat, day.total(\.fatGrams), color: VitaPalette.fat)
        }
    }

    private func macro(_ metric: HealthTrendMetric, _ grams: Double, color: Color) -> some View {
        Button { onOpenMetric(metric) } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: VitaSpacing.xxSmall) {
                    Circle().fill(color).frame(width: 8, height: 8)
                    Text(metric.title)
                        .font(.caption)
                        .foregroundStyle(VitaPalette.quietText)
                    VitaChevron().imageScale(.small)
                }
                Text(VitaFormat.grams(grams))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(metric.title)
        .accessibilityValue(VitaFormat.grams(grams))
        .accessibilityHint("Verlauf anzeigen")
        .accessibilityIdentifier("nutrition.macro.\(metric.rawValue)")
    }

    private func nutrientDetails(_ day: NutritionDiaryDay) -> some View {
        LazyVGrid(
            columns: dynamicTypeSize.isAccessibilitySize
                ? [GridItem(.flexible())]
                : [GridItem(.flexible(), spacing: VitaSpacing.large), GridItem(.flexible())],
            alignment: .leading,
            spacing: VitaSpacing.small
        ) {
            nutrientTile("Zucker", day.total(\.sugarGrams))
            nutrientTile("Ballaststoffe", day.total(\.fiberGrams))
            nutrientTile("Gesättigte Fettsäuren", day.total(\.saturatedFatGrams))
            nutrientTile("Salz", day.total(\.saltGrams))
        }
        .padding(.top, VitaSpacing.xSmall)
    }

    private func nutrientTile(_ title: String, _ value: Double) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: VitaSpacing.xxSmall)
            Text("\(VitaFormat.decimal(value)) g")
                .font(.caption.weight(.semibold).monospacedDigit())
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(VitaFormat.decimal(value)) g")
    }
}

// MARK: - DiaryCalorieRing

/// Kleiner Kalorienring mit Besteck für die Tagesziel-Karte.
struct DiaryCalorieRing: View {
    let progress: Double
    @ScaledMetric(relativeTo: .title3) private var size: CGFloat = 60
    @ScaledMetric(relativeTo: .title3) private var lineWidth: CGFloat = 8

    var body: some View {
        let side = min(size, 96)
        let line = min(lineWidth, 12)
        ZStack {
            Circle().stroke(VitaPalette.calories.opacity(0.18), lineWidth: line)
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(VitaPalette.calories.gradient, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.smooth, value: progress)
            Image(systemName: "fork.knife")
                .font(.title3)
                .foregroundStyle(VitaPalette.calories)
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}
