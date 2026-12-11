import PasukiUI
import SwiftData
import SwiftUI

// MARK: - OverviewView

/// Zeigt Tagesziele, Gesundheitswerte und den aktuellen Wasserverbrauch an.
struct OverviewView: View {
    // MARK: - Daten

    /// Ermöglicht einen erneuten HealthKit-Ladevorgang nach dem App-Wechsel.
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) var modelContext
    @Environment(\.dynamicTypeSize) var dynamicTypeSize

    @Query(sort: \Habit.createdAt) var habits: [Habit]
    @Query var habitCompletions: [HabitCompletion]

    /// Das Datum, für das die Übersicht den Wasserverbrauch zeigt.
    let selectedDate: Date

    @Query(sort: \WaterEntry.date, order: .forward)
    private var waterEntries: [WaterEntry]

    @Query(sort: \NutritionEntry.date, order: .forward)
    private var nutritionEntries: [NutritionEntry]

    @Query(sort: \WeightEntry.date, order: .reverse)
    var weightEntries: [WeightEntry]

    @State private var healthMetrics: HealthMetrics?
    @State private var healthErrorMessage: String?
    /// Die Health-Freigabe wird erst nach dieser kurzen Erklärung abgefragt.
    @AppStorage("health.introShown") private var healthIntroShown = false
    /// „Später“ blendet die Erklärkarte aus; die Verbindung bleibt im Tageswerte-Abschnitt anbietbar.
    @AppStorage("health.introDeferred") private var healthIntroDeferred = false

    // MARK: - Eingaben

    let accentColor: Color
    let calorieGoal: Int
    let waterGoal: Int
    let onOpenWaterTrend: () -> Void
    let onOpenHealthMetric: (HealthTrendMetric) -> Void
    var userName = ""
    var onAddMeal: () -> Void = {}
    var onQuickWater: (Int) -> Void = { _ in }
    var onOtherWater: () -> Void = {}
    var onAddWeight: () -> Void = {}
    /// Namensraum für den Zoom-Übergang zum Verlauf.
    var zoomNamespace: Namespace.ID?
    /// Wechselt den Tag: -1 zurück, +1 vor.
    var onChangeDay: (Int) -> Void = { _ in }

    init(
        selectedDate: Date = .now,
        calorieGoal: Int = 1800,
        waterGoal: Int = 2500,
        accentColor: Color,
        userName: String = "",
        onAddMeal: @escaping () -> Void = {},
        onQuickWater: @escaping (Int) -> Void = { _ in },
        onOtherWater: @escaping () -> Void = {},
        onAddWeight: @escaping () -> Void = {},
        zoomNamespace: Namespace.ID? = nil,
        onChangeDay: @escaping (Int) -> Void = { _ in },
        onOpenWaterTrend: @escaping () -> Void = {},
        onOpenHealthMetric: @escaping (HealthTrendMetric) -> Void = { _ in }
    ) {
        self.selectedDate = selectedDate
        self.userName = userName
        self.onAddMeal = onAddMeal
        self.onQuickWater = onQuickWater
        self.onOtherWater = onOtherWater
        self.onAddWeight = onAddWeight
        self.zoomNamespace = zoomNamespace
        self.onChangeDay = onChangeDay
        self.calorieGoal = calorieGoal
        self.waterGoal = waterGoal
        self.accentColor = accentColor
        self.onOpenWaterTrend = onOpenWaterTrend
        self.onOpenHealthMetric = onOpenHealthMetric
    }

    // MARK: - Berechnete Werte

    var consumedWater: Int {
        waterEntries
            .filter { Calendar.current.isDate($0.date, inSameDayAs: selectedDate) }
            .reduce(0) { $0 + $1.amount }
    }

    /// Summiert die gespeicherten Ernährungseinträge des ausgewählten Tages.
    var consumedCalories: Int {
        Int(dayNutritionEntries.reduce(0) { $0 + $1.calories }.rounded())
    }

    /// Liefert nur die Ernährungseinträge des aktuell ausgewählten Tages.
    /// Dadurch bleiben Kalorien und Makronährstoffe immer synchron.
    private var dayNutritionEntries: [NutritionEntry] {
        nutritionEntries.filter {
            Calendar.current.isDate($0.date, inSameDayAs: selectedDate)
        }
    }

    /// Summiert einen Nährwert des Tages. Ohne Einträge bleibt der Wert nil,
    /// damit die Übersicht „– g“ statt eines irreführenden Nullwerts zeigt.
    func nutritionTotal(
        _ keyPath: KeyPath<NutritionEntry, Double>
    ) -> Double? {
        guard !dayNutritionEntries.isEmpty else { return nil }
        return dayNutritionEntries.reduce(0) { $0 + $1[keyPath: keyPath] }
    }

    /// Wischen nach rechts zeigt den Vortag, nach links den nächsten Tag.
    private var daySwipe: some Gesture {
        DragGesture(minimumDistance: 40)
            .onEnded { value in
                let horizontal = value.translation.width
                guard abs(horizontal) > abs(value.translation.height) * 2 else { return }
                onChangeDay(horizontal > 0 ? -1 : 1)
            }
    }

    /// Tagesnavigation, die unter dem großen Titel mitscrollt.
    var dayHeader: AnyView?

    func dayHeader(_ header: some View) -> Self {
        var copy = self
        copy.dayHeader = AnyView(header)
        return copy
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let dayHeader { dayHeader }
                calorieCard
                waterCard
                habitsCard
                weightCard

                VitaSectionHeader(title: "Tageswerte", detail: healthStatusText)
                    .padding(.horizontal, 4)
                    .padding(.top, 8)

                if showsHealthIntro {
                    healthIntroCard
                } else {
                    DailyMetricsSummaryCard(
                        accentColor: accentColor,
                        healthMetrics: healthMetrics,
                        isConnected: healthIntroShown,
                        zoomNamespace: zoomNamespace,
                        onConnect: connectHealth,
                        onMetricTap: onOpenHealthMetric
                    )
                }

                if let healthErrorMessage {
                    Text("Apple Health: \(healthErrorMessage)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .appBackground()
        .navigationTitle(greetingTitle)
        .simultaneousGesture(daySwipe)
        .task(id: selectedDate) {
            await loadHealthMetrics()
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }

            // HealthKit kann während der Hintergrundphase neue Werte erhalten.
            // Beim Zurückkehren werden diese Werte deshalb erneut gelesen.
            Task {
                await loadHealthMetrics()
            }
        }
    }

    // MARK: - Apple Health

    private var showsHealthIntro: Bool {
        !healthIntroShown && !healthIntroDeferred && !HealthKitService.isDisabledForCurrentProcess
    }

    private func connectHealth() {
        healthIntroShown = true
        Task { await loadHealthMetrics() }
    }

    private var healthIntroCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Mit Apple Health verbinden", systemImage: "heart.text.square.fill")
                .font(.headline)
            Text("Elyra Vita liest Schritte, Distanz, Energieverbrauch und dein Gewicht aus Apple Health und schreibt dein Gewicht und dein Wasser dorthin. Die Daten bleiben auf deinem Gerät und in deinem Konto.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("Weiter", action: connectHealth)
                    .buttonStyle(.borderedProminent)
                Button("Später") { healthIntroDeferred = true }
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .vitaCardBackground()
    }

    private var healthStatusText: String {
        if !healthIntroShown { return "Health · nicht verbunden" }
        if healthMetrics?.containsData == true {
            return "Health · geladen"
        }

        if healthErrorMessage != nil {
            return "Health · Fehler"
        }

        if healthMetrics != nil {
            return "Health · keine Daten"
        }

        return "Health · wird geladen"
    }

    @MainActor
    private func loadHealthMetrics() async {
        healthMetrics = nil
        healthErrorMessage = nil

        guard healthIntroShown, !HealthKitService.isDisabledForCurrentProcess else {
            return
        }

        do {
            let service = HealthKitService.shared
            try await service.requestAuthorization()
            healthMetrics = try await service.metrics(for: selectedDate)
        } catch {
            healthErrorMessage = error.localizedDescription
        }
    }
}

// MARK: - Preview

#Preview("OverviewView") {
    OverviewView(accentColor: .blue)
        .modelContainer(
            for: [WaterEntry.self, NutritionEntry.self, CustomFood.self, WeightEntry.self, Habit.self, HabitCompletion.self],
            inMemory: true
        )
}
