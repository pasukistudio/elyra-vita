import SwiftUI

// MARK: - Tagesziel

extension NutritionView {
    /// Kompakte Tagesziel-Karte: Ring, übrige Kilokalorien, Makros in einer Zeile.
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
                        Text("\(VitaFormat.kcal(abs(remaining))) \(remaining >= 0 ? "übrig" : "drüber")")
                            .font(.title3.weight(.bold).monospacedDigit())
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .contentTransition(.numericText(value: Double(remaining)))
                            .animation(.smooth, value: remaining)
                        Text("\(VitaFormat.number(consumed)) von \(VitaFormat.kcal(calorieGoal))")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        macroLine(day)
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
            .accessibilityValue(summaryAccessibilityValue(day, consumed: consumed, remaining: remaining))
            .accessibilityHint(showingNutrientDetails ? "Weitere Nährwerte ausblenden" : "Weitere Nährwerte anzeigen")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("nutrition.summary")

            if showingNutrientDetails {
                nutrientDetails(day)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.vertical, VitaSpacing.xSmall)
    }

    private func summaryAccessibilityValue(_ day: NutritionDiaryDay, consumed: Int, remaining: Int) -> String {
        let status = remaining >= 0 ? "übrig" : "über dem Ziel"
        let protein = VitaFormat.grams(day.total(\.proteinGrams))
        let carbohydrates = VitaFormat.grams(day.total(\.carbohydratesGrams))
        let fat = VitaFormat.grams(day.total(\.fatGrams))
        let eaten = "\(VitaFormat.number(consumed)) von \(VitaFormat.kcal(calorieGoal)) gegessen"
        return "\(VitaFormat.kcal(abs(remaining))) \(status), \(eaten), "
            + "Eiweiß \(protein), Kohlenhydrate \(carbohydrates), Fett \(fat)"
    }

    /// „E 42 g  K 180 g  F 22 g“ in den Bedeutungsfarben; bricht bei großer
    /// Schrift in Zeilen um statt Wörter zu trennen.
    private func macroLine(_ day: NutritionDiaryDay) -> some View {
        let items = Group {
            macroText("E", day.total(\.proteinGrams), color: VitaPalette.protein)
            macroText("K", day.total(\.carbohydratesGrams), color: VitaPalette.carbohydrates)
            macroText("F", day.total(\.fatGrams), color: VitaPalette.fat)
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: VitaSpacing.medium) { items }
            VStack(alignment: .leading, spacing: VitaSpacing.xxSmall) { items }
        }
    }

    private func macroText(_ letter: String, _ grams: Double, color: Color) -> some View {
        Text("\(letter) \(VitaFormat.grams(grams))")
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundStyle(color.vitaReadable)
            .lineLimit(1)
            .fixedSize()
    }

    private func nutrientDetails(_ day: NutritionDiaryDay) -> some View {
        LazyVGrid(
            columns: dynamicTypeSize.isAccessibilitySize
                ? [GridItem(.flexible())]
                : [GridItem(.flexible(), spacing: VitaSpacing.large), GridItem(.flexible())],
            alignment: .leading,
            spacing: VitaSpacing.small
        ) {
            nutrientTile("Eiweiß", day.total(\.proteinGrams))
            nutrientTile("Kohlenhydrate", day.total(\.carbohydratesGrams))
            nutrientTile("Fett", day.total(\.fatGrams))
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

/// Kleiner Kalorienring mit Flamme für die Tagesziel-Karte.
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
            Image(systemName: "flame.fill")
                .font(.title3)
                .foregroundStyle(VitaPalette.calories)
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}
