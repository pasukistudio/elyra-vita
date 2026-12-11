import PasukiUI
import SwiftData
import SwiftUI

// MARK: - CaptureAction

/// Was im Blatt „Erfassen“ gewählt wurde. Die Ausführung übernimmt ContentView,
/// damit dieselben Dialoge wie auf den Seiten geöffnet werden.
enum CaptureAction: Equatable {
    case meal
    case scan
    case water
    case quickWater(Int)
    case weight
    case habits
    /// Favorisiertes Lebensmittel direkt mit Mengenabfrage buchen.
    case favorite(NutritionFood)
}

// MARK: - CaptureView

/// Schnellaktionen hinter dem abgesetzten Erfassen-Tab: vier Kacheln mit
/// aktuellem Stand, Wasser-Schnellwahl, Favoriten und Barcode.
struct CaptureView: View {
    let selectedDate: Date
    let accentColor: Color
    let waterFavorites: [Int]
    let waterGoal: Int
    let onSelect: (CaptureAction) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @Query private var waterEntries: [WaterEntry]
    @Query private var weightEntries: [WeightEntry]
    @Query private var habits: [Habit]
    @Query private var habitCompletions: [HabitCompletion]
    @Query private var favoriteFoods: [FavoriteFood]

    /// Höchstens so viele Favoriten zeigt das Blatt; der Rest steht in „Essen“.
    static let favoriteLimit = 3

    /// Löst die Rückmeldung beim Antippen einer Aktion aus.
    @State private var feedbackTrigger = 0

    init(
        selectedDate: Date,
        accentColor: Color,
        waterFavorites: [Int],
        waterGoal: Int = 2500,
        onSelect: @escaping (CaptureAction) -> Void
    ) {
        self.selectedDate = selectedDate
        self.accentColor = accentColor
        self.waterFavorites = waterFavorites
        self.waterGoal = waterGoal
        self.onSelect = onSelect

        let calendar = Calendar.current
        let start = calendar.startOfDay(for: selectedDate)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? selectedDate
        _waterEntries = Query(filter: #Predicate<WaterEntry> { $0.date >= start && $0.date < end })

        var weights = FetchDescriptor<WeightEntry>(
            predicate: #Predicate { $0.date < end },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        weights.fetchLimit = 1
        _weightEntries = Query(weights)

        var favorites = FetchDescriptor<FavoriteFood>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        favorites.fetchLimit = Self.favoriteLimit
        _favoriteFoods = Query(favorites)
    }

    private var summary: CaptureSummary {
        CaptureSummary.make(
            water: waterEntries,
            weights: weightEntries,
            habits: habits,
            completions: habitCompletions,
            on: selectedDate,
            waterGoal: waterGoal
        )
    }

    private var columns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return Array(repeating: GridItem(.flexible(), spacing: VitaSpacing.medium), count: count)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VitaSpacing.large) {
                    tiles

                    if !waterFavorites.isEmpty {
                        sectionTitle("Wasser schnell")
                        quickWaterButtons
                    }

                    if !favoriteFoods.isEmpty {
                        sectionTitle("Favoriten")
                        favoritesCard
                    }

                    sectionTitle("Weiteres")
                    VitaCard(padding: 0) {
                        row("Barcode scannen", systemImage: "barcode.viewfinder", color: .gray, id: "capture.scan") {
                            select(.scan)
                        }
                    }
                }
                .padding(VitaSpacing.page)
            }
            .appBackground()
            .navigationTitle(BookingDayTitle.title("Erfassen", for: selectedDate))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen", systemImage: "xmark") { dismiss() }
                }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: feedbackTrigger)
        }
    }

    // MARK: - Bausteine

    private var tiles: some View {
        let summary = summary
        return LazyVGrid(columns: columns, spacing: VitaSpacing.medium) {
            tile("Mahlzeit", detail: "Frühstück bis Snack", systemImage: "fork.knife",
                 color: VitaPalette.calories, id: "meal") { select(.meal) }
            tile("Wasser", detail: summary.waterDetail, systemImage: "drop.fill",
                 color: VitaPalette.water, id: "water") { select(.water) }
            tile("Gewicht", detail: summary.weightDetail, systemImage: "scalemass.fill",
                 color: VitaPalette.weight, id: "weight") { select(.weight) }
            tile("Gewohnheit", detail: summary.habitsDetail, systemImage: "checkmark.seal.fill",
                 color: VitaPalette.habits, id: "habits") { select(.habits) }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
            .padding(.top, VitaSpacing.xxSmall)
    }

    private var quickWaterButtons: some View {
        // Bei großer Schrift untereinander, sonst nebeneinander gleich breit.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: VitaSpacing.small))
            : AnyLayout(HStackLayout(spacing: VitaSpacing.small))
        return layout {
            ForEach(waterFavorites.prefix(4), id: \.self) { milliliters in
                Button { select(.quickWater(milliliters)) } label: {
                    Text("+\(VitaFormat.water(milliliters))")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .foregroundStyle(VitaPalette.water.vitaReadable)
                        .background(
                            VitaPalette.water.opacity(0.15),
                            in: RoundedRectangle(cornerRadius: VitaMetrics.innerRadius, style: .continuous)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: VitaMetrics.innerRadius, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(milliliters) Milliliter Wasser hinzufügen")
                .accessibilityIdentifier("capture.quickWater.\(milliliters)")
            }
        }
    }

    private var favoritesCard: some View {
        VitaCard(padding: 0) {
            VStack(spacing: 0) {
                ForEach(Array(favoriteFoods.enumerated()), id: \.element.id) { index, favorite in
                    if index > 0 {
                        Divider().padding(.leading, 56)
                    }
                    row(
                        favorite.name,
                        detail: favoriteDetail(favorite),
                        systemImage: "star.fill",
                        color: VitaPalette.favorite,
                        id: "capture.favorite.\(index)"
                    ) {
                        select(.favorite(favorite.nutritionFood))
                    }
                }
            }
        }
    }

    /// „Marke · 59 kcal pro 100 g“ wie in der Lebensmittelsuche.
    private func favoriteDetail(_ favorite: FavoriteFood) -> String {
        let food = favorite.nutritionFood
        let basis = food.unit == "portion" ? "pro Portion" : "pro 100 \(food.inputUnitSymbol)"
        let energy = "\(VitaFormat.kcal(NutritionFoodRow.calories(for: food))) \(basis)"
        return food.brand.isEmpty ? energy : "\(food.brand) · \(energy)"
    }

    private func tile(
        _ title: String,
        detail: String,
        systemImage: String,
        color: Color,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        // Bei großer Schrift Symbol links neben dem Text, damit vier Kacheln
        // nicht mehrere Bildschirme füllen.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(HStackLayout(alignment: .center, spacing: VitaSpacing.medium))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: VitaSpacing.medium))
        return Button(action: action) {
            layout {
                VitaIconTile(systemImage: systemImage, color: color, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .vitaCard(padding: 14)
            .contentShape(RoundedRectangle(cornerRadius: VitaMetrics.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("capture.\(id)")
    }

    private func row(
        _ title: String,
        detail: String? = nil,
        systemImage: String,
        color: Color,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: VitaSpacing.medium) {
                VitaIconTile(systemImage: systemImage, color: color, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    if let detail {
                        Text(detail)
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: VitaSpacing.small)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(id)
    }

    private func select(_ action: CaptureAction) {
        feedbackTrigger += 1
        onSelect(action)
    }
}

#Preview("Erfassen") {
    CaptureView(selectedDate: .now, accentColor: VitaBrand.color, waterFavorites: [150, 250, 330, 500]) { _ in }
        .modelContainer(for: [WaterEntry.self, WeightEntry.self, Habit.self, HabitCompletion.self, FavoriteFood.self],
                        inMemory: true)
}
