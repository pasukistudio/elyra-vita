import Combine
import HealthKit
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

    /// Wasser und Essen nur vom gewählten Tag, Gewicht bis zu diesem Tag;
    /// die Abfragen entstehen im `init`.
    @Query private var waterEntries: [WaterEntry]

    @Query private var nutritionEntries: [NutritionEntry]

    @Query var weightEntries: [WeightEntry]

    @Query(sort: \TodoList.createdAt) var todoLists: [TodoList]
    @Query var todoTasks: [TodoTask]
    /// Für die Aufgaben mit Punkten: was heute dran und schon abgehakt ist.
    @Query(sort: \TaskCompletion.createdAt, order: .reverse) var taskCompletions: [TaskCompletion]
    /// Abhaken mit Punkten geht wie im Tab Aufgaben über den Server.
    @State var choreActions = ChoreActions()
    @State var pendingChoreUndo: TaskCompletion?

    /// Reihenfolge und Sichtbarkeit der Karten („Karten anpassen“).
    @AppStorage(TodayCardLayout.storageKey) private var cardLayoutData = Data()

    /// Schnellwahl-Mengen; werden in den Einstellungen gepflegt.
    @State var waterFavorites = WaterFavorites.load()
    /// Mindestbreite eines Wasser-Knopfs; bei großer Schrift weniger Spalten.
    @ScaledMetric(relativeTo: .subheadline) var waterChipWidth: CGFloat = 90

    @State private var healthMetrics: HealthMetrics?
    @State private var healthErrorMessage: String?
    /// Die Health-Freigabe wird erst nach dieser kurzen Erklärung abgefragt.
    @AppStorage("health.introShown") private var healthIntroShown = false
    /// „Später“ blendet die Erklärkarte aus; die Verbindung bleibt im Tageswerte-Abschnitt anbietbar.
    @AppStorage("health.introDeferred") private var healthIntroDeferred = false

    // MARK: - Eingaben

    @Environment(\.elyraAccentColor) var accentColor
    let calorieGoal: Int
    let waterGoal: Int
    /// Öffnet die Mahlzeiten des Tages.
    let onOpenMeals: () -> Void
    let onOpenWaterTrend: () -> Void
    let onOpenHealthMetric: (HealthTrendMetric) -> Void
    var onAddMeal: () -> Void = {}
    var onQuickWater: (Int) -> Void = { _ in }
    var onOtherWater: () -> Void = {}
    var onAddWeight: () -> Void = {}
    /// Namensraum für den Zoom-Übergang zum Verlauf.
    var zoomNamespace: Namespace.ID?
    /// Wechselt den Tag: -1 zurück, +1 vor.
    var onChangeDay: (Int) -> Void = { _ in }
    /// Öffnet „Karten anpassen“.
    var onCustomizeCards: () -> Void = {}

    init(
        selectedDate: Date = .now,
        calorieGoal: Int = 1800,
        waterGoal: Int = 2500,
        onAddMeal: @escaping () -> Void = {},
        onQuickWater: @escaping (Int) -> Void = { _ in },
        onOtherWater: @escaping () -> Void = {},
        onAddWeight: @escaping () -> Void = {},
        zoomNamespace: Namespace.ID? = nil,
        onChangeDay: @escaping (Int) -> Void = { _ in },
        onCustomizeCards: @escaping () -> Void = {},
        onOpenMeals: @escaping () -> Void = {},
        onOpenWaterTrend: @escaping () -> Void = {},
        onOpenHealthMetric: @escaping (HealthTrendMetric) -> Void = { _ in }
    ) {
        self.selectedDate = selectedDate
        let start = Calendar.current.startOfDay(for: selectedDate)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? selectedDate
        _waterEntries = Query(filter: #Predicate<WaterEntry> { $0.date >= start && $0.date < end })
        _nutritionEntries = Query(filter: #Predicate<NutritionEntry> { $0.date >= start && $0.date < end })
        var weights = FetchDescriptor<WeightEntry>(
            predicate: #Predicate { $0.date < end },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        // Die Karte zeigt höchstens die letzten 14 Messungen.
        weights.fetchLimit = 14
        _weightEntries = Query(weights)
        self.onAddMeal = onAddMeal
        self.onQuickWater = onQuickWater
        self.onOtherWater = onOtherWater
        self.onAddWeight = onAddWeight
        self.zoomNamespace = zoomNamespace
        self.onChangeDay = onChangeDay
        self.onCustomizeCards = onCustomizeCards
        self.calorieGoal = calorieGoal
        self.waterGoal = waterGoal
        self.onOpenMeals = onOpenMeals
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

    var body: some View {
        let cards = TodayCardLayout(data: cardLayoutData).visibleCards
        ScrollView {
            VStack(spacing: VitaSpacing.cards) {
                VitaRootHeader()
                // Wischen wechselt den Tag nur auf den Karten; der Tagesstreifen
                // darüber blättert selbst durch die Wochen.
                VStack(spacing: VitaSpacing.cards) {
                    ForEach(cards) { card in
                        cardView(card)
                    }
                    if cards.isEmpty {
                        allHiddenHint
                    } else {
                        Button("Karten anpassen", systemImage: "rectangle.3.group", action: onCustomizeCards)
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("overview.customizeCards")
                    }
                    hiddenEntries(visible: cards)
                }
                .contentShape(.rect)
                .simultaneousGesture(daySwipe)
            }
            .padding(.horizontal, VitaSpacing.page)
            .padding(.top, VitaSpacing.belowHeader)
            .padding(.bottom, VitaSpacing.xLarge)
            .animation(.snappy, value: cards)
        }
        .vitaPageBackground()
        .choreAlerts(actions: choreActions, pendingUndo: $pendingChoreUndo)
        // StoreKit verschickt diese Mitteilung auch aus Hintergrund-Threads.
        .onReceive(
            NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
                .receive(on: DispatchQueue.main)
        ) { _ in
            let favorites = WaterFavorites.load()
            if favorites != waterFavorites { waterFavorites = favorites }
        }
        .task(id: selectedDate) {
            await loadHealthMetrics()
            if Calendar.current.isDateInToday(selectedDate) {
                await HabitAutoCheckService.shared.refreshAndReschedule(in: modelContext)
            }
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

    // MARK: - Karten

    @ViewBuilder
    private func cardView(_ card: TodayCard) -> some View {
        switch card {
        case .calories: calorieCard
        case .water: waterCard
        case .habits: habitsCard
        case .weight: weightCard
        case .tasks: tasksCard
        case .health: healthSection
        }
    }

    /// Eintragen ohne Karte: Wer Kalorien, Wasser oder Gewicht ausblendet, kommt
    /// hier weiterhin zu den Mahlzeiten und den Dialogen.
    @ViewBuilder
    private func hiddenEntries(visible: [TodayCard]) -> some View {
        let hidden = [TodayCard.calories, .water, .weight].filter { !visible.contains($0) }
        if !hidden.isEmpty {
            VitaFlowLayout {
                ForEach(hidden) { card in
                    switch card {
                    case .calories:
                        Button("Mahlzeiten", systemImage: "fork.knife", action: onOpenMeals)
                            .buttonStyle(.vitaTone(.food))
                            .accessibilityIdentifier("overview.hidden.meals")
                    case .water:
                        Button("Wasser eintragen", systemImage: "drop.fill", action: onOtherWater)
                            .buttonStyle(.vitaTone(.water))
                    default:
                        Button("Gewicht eintragen", systemImage: "scalemass.fill", action: onAddWeight)
                            .buttonStyle(.vitaTone(.weight))
                    }
                }
            }
        }
    }

    private var allHiddenHint: some View {
        VitaEmptyState(
            title: "Alle Karten ausgeblendet",
            systemImage: "rectangle.stack",
            message: "Blende unter „Karten anpassen“ wieder Karten ein.",
            tint: accentColor
        ) {
            Button("Karten anpassen", action: onCustomizeCards)
                .buttonStyle(.vitaProminent)
        }
    }

    // MARK: - Apple Health

    /// Tageswerte mit Kopf, Erklärkarte oder kompakten Kacheln und Fehlerhinweis.
    private var healthSection: some View {
        VStack(alignment: .leading, spacing: VitaSpacing.small) {
            VitaSectionHeader(title: "Tageswerte", detail: healthStatusText)
                .padding(.horizontal, 4)
                .padding(.top, VitaSpacing.xSmall)

            if showsHealthIntro {
                healthIntroCard
            } else {
                DailyMetricsSummaryCard(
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
    }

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
            Text("Elyra Vita liest Schritte, Distanz, Energieverbrauch und dein Gewicht aus Apple Health und schreibt dein Gewicht und dein Wasser dorthin. Für Gewohnheiten mit Automatik liest sie auch Trainingsminuten und Schlaf. Die Daten bleiben auf deinem Gerät.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("Weiter", action: connectHealth)
                    .buttonStyle(.vitaProminent)
                Button("Später") { healthIntroDeferred = true }
                    .buttonStyle(.bordered)
            }
        }
        .vitaCard()
    }

    private var healthStatusText: String {
        // Sonst stünde nach „Verbinden“ dauerhaft „wird geladen“ (wie im Profil: nicht verfügbar).
        if HealthKitService.isDisabledForCurrentProcess || !HKHealthStore.isHealthDataAvailable() {
            return "Health · nicht verfügbar"
        }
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
        // Die alten Werte bleiben stehen, bis die neuen da sind; sonst flackert die Kachel.
        healthErrorMessage = nil

        guard healthIntroShown, !HealthKitService.isDisabledForCurrentProcess else {
            healthMetrics = nil
            return
        }

        let requestedDate = selectedDate
        do {
            let service = HealthKitService.shared
            try await service.requestAuthorization()
            let metrics = try await service.metrics(for: requestedDate)
            // Ein überholter Lauf darf keine Werte eines anderen Tages setzen. Läufe
            // ohne eigene Aufgabe (App aktiv, Health verbinden) werden nie abgebrochen:
            // Dort entscheidet, ob der Tag noch derselbe ist.
            guard !Task.isCancelled, Calendar.current.isDate(requestedDate, inSameDayAs: selectedDate) else { return }
            healthMetrics = metrics
        } catch {
            // Ein abgebrochener Lauf (schneller Tageswechsel) lässt den Stand in Ruhe.
            guard !Task.isCancelled, Calendar.current.isDate(requestedDate, inSameDayAs: selectedDate) else { return }
            healthMetrics = nil
            healthErrorMessage = error.localizedDescription
        }
    }
}

// MARK: - Preview

#Preview("OverviewView") {
    OverviewView()
        .modelContainer(
            for: [WaterEntry.self, NutritionEntry.self, CustomFood.self, WeightEntry.self, Habit.self, HabitCompletion.self, TodoList.self, TodoTask.self],
            inMemory: true
        )
}
