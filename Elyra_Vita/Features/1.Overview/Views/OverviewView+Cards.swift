import Charts
import SwiftData
import SwiftUI

// MARK: - Karten der Heute-Seite

extension OverviewView {
    var greetingHeader: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(selectedDate.formatted(
                .dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "de_DE"))
            ))
            .font(.subheadline)
            .foregroundStyle(.secondary)
            Text(userName.isEmpty ? greeting : "\(greeting), \(userName)")
                .font(.title.weight(.bold))
        }
        .padding(.horizontal, 4)
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5 ..< 11: "Guten Morgen"
        case 11 ..< 18: "Hallo"
        default: "Guten Abend"
        }
    }

    var calorieCard: some View {
        let remaining = calorieGoal - consumedCalories
        return VStack(alignment: .leading, spacing: 16) {
            Button { onOpenHealthMetric(.calories) } label: {
                // Bei sehr großer Schrift steht der Ring unter dem Text statt daneben.
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                    : AnyLayout(HStackLayout())
                layout {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(remaining >= 0 ? "Noch übrig" : "Über dem Ziel")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("\(abs(remaining)) kcal")
                            .font(.largeTitle.weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .contentTransition(.numericText(value: Double(remaining)))
                            .animation(.smooth, value: remaining)
                        Text("\(consumedCalories) von \(calorieGoal) gegessen")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    VitaRing(
                        progress: calorieGoal > 0 ? Double(consumedCalories) / Double(calorieGoal) : 0,
                        color: accentColor
                    )
                }
            }
            .buttonStyle(.plain)
            .vitaZoomSource(id: HealthTrendMetric.calories, in: zoomNamespace)

            macroRow

            Button(action: onAddMeal) {
                Text("Mahlzeit erfassen")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.borderedProminent)
        }
        .vitaCard()
    }

    /// Die Balken zeigen den Anteil an der gegessenen Energie, nicht ein Ziel.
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
        return VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { items() }
                VStack(spacing: 8) { items() }
            }
            Text("Anteil an der gegessenen Energie")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func macro(_ metric: HealthTrendMetric, _ title: String, grams: Double, share: Double, color: Color) -> some View {
        Button { onOpenHealthMetric(metric) } label: {
            macroContent(title, grams: grams, share: share, color: color)
        }
        .buttonStyle(.plain)
        .vitaZoomSource(id: metric, in: zoomNamespace)
        .accessibilityHint("Verlauf anzeigen")
    }

    private func macroContent(_ title: String, grams: Double, share: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("\(title) \(grams.formatted(.number.precision(.fractionLength(0)))) g")
                .font(.caption.weight(.semibold))
            SwiftUI.ProgressView(value: min(share, 1))
                .tint(color)
            Text("\(Int((min(share, 1) * 100).rounded())) %")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var waterCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: onOpenWaterTrend) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Wasser").font(.headline)
                    Spacer()
                    Text("\(consumedWater) / \(waterGoal) ml")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText(value: Double(consumedWater)))
                        .animation(.smooth, value: consumedWater)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .vitaZoomSource(id: HealthTrendMetric.water, in: zoomNamespace)
            SwiftUI.ProgressView(value: waterGoal > 0 ? min(Double(consumedWater) / Double(waterGoal), 1) : 0)
                .tint(VitaPalette.water)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { waterButtons }
                VStack(spacing: 8) { waterButtons }
            }
        }
        .vitaCard()
    }

    @ViewBuilder
    private var waterButtons: some View {
        waterButton("+ 250 ml") { onQuickWater(250) }
        waterButton("+ 500 ml") { onQuickWater(500) }
        waterButton("Andere", action: onOtherWater)
    }

    private func waterButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 28)
        }
        .buttonStyle(.bordered)
        .tint(VitaPalette.water)
    }

    @ViewBuilder
    var habitsCard: some View {
        let due = dueHabits
        if !due.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                VitaSectionHeader(
                    title: "Gewohnheiten",
                    detail: "\(due.filter(isDone).count) von \(due.count)"
                )
                ForEach(due) { habit in
                    Button { toggle(habit) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: isDone(habit) ? "checkmark.circle.fill" : "circle")
                    .vitaCheck(isOn: isDone(habit))
                                .font(.title3)
                                .foregroundStyle(isDone(habit) ? accentColor : .secondary)
                            Text(habit.name)
                                .strikethrough(isDone(habit))
                                .foregroundStyle(isDone(habit) ? .secondary : .primary)
                            Spacer()
                            if let time = habit.reminderTimeOrNil {
                                Text(time)
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .vitaCard()
        }
    }

    private var dueHabits: [Habit] {
        habits.filter { habit in
            guard !habit.isArchived else { return false }
            let days = habitCompletions.filter { $0.habitID == habit.id }.map(\.day)
            return isDone(habit) || habit.isDue(on: selectedDate, completionDays: days)
        }
        .sorted { $0.isBeforeByTime($1) }
    }

    private func isDone(_ habit: Habit) -> Bool {
        habitCompletions.contains {
            $0.habitID == habit.id && Calendar.current.isDate($0.day, inSameDayAs: selectedDate)
        }
    }

    private func toggle(_ habit: Habit) {
        let matching = habitCompletions.filter {
            $0.habitID == habit.id && Calendar.current.isDate($0.day, inSameDayAs: selectedDate)
        }
        if matching.isEmpty {
            modelContext.insert(HabitCompletion(habitID: habit.id, day: selectedDate))
        } else {
            matching.forEach(modelContext.delete)
        }
        PersistenceErrorReporter.save(modelContext, operation: "Habit-Abschluss ändern")
    }

    // MARK: - Gewicht

    var weightCard: some View {
        let upToSelectedDay = weightEntries.filter { $0.date < endOfSelectedDay }
        let latest = upToSelectedDay.first
        let previous = upToSelectedDay.dropFirst().first
        let recent = Array(upToSelectedDay.prefix(14).reversed())
        return HStack(spacing: 12) {
            Button {
                if latest == nil {
                    onAddWeight()
                } else {
                    onOpenHealthMetric(.weight)
                }
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Gewicht").font(.headline)
                        if let latest {
                            Text("\(latest.weightKilograms.formatted(.number.precision(.fractionLength(1)))) kg")
                                .font(.title2.weight(.bold))
                            if let previous {
                                Text(weightChangeText(latest.weightKilograms - previous.weightKilograms))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Text("Noch keine Messung")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    if recent.count > 1 {
                        Chart(recent) { entry in
                            LineMark(
                                x: .value("Datum", entry.date),
                                y: .value("kg", entry.weightKilograms)
                            )
                            .foregroundStyle(accentColor)
                            .interpolationMethod(.catmullRom)
                        }
                        .chartXAxis(.hidden)
                        .chartYAxis(.hidden)
                        .chartYScale(domain: .automatic(includesZero: false))
                        .frame(width: 96, height: 40)
                        .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .vitaZoomSource(id: HealthTrendMetric.weight, in: zoomNamespace)

            Button(action: onAddWeight) {
                Image(systemName: "plus.circle.fill")
                    .font(.title)
                    .foregroundStyle(accentColor)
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

    private func weightChangeText(_ change: Double) -> String {
        guard abs(change) >= 0.05 else { return "unverändert zur letzten Messung" }
        let value = change.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always()))
        return "\(value) kg zur letzten Messung"
    }
}
