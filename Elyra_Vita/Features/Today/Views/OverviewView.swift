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

    @Query var nutritionEntries: [NutritionEntry]

    @Query var weightEntries: [WeightEntry]

    @Query(sort: \TodoList.createdAt) var todoLists: [TodoList]
    @Query var todoTasks: [TodoTask]
    /// Für die Aufgaben mit Punkten: was heute dran und schon abgehakt ist.
    @Query(sort: \TaskCompletion.createdAt, order: .reverse) var taskCompletions: [TaskCompletion]
    /// Eigene Reihenfolge und gezeigte Liste im Tab Aufgaben.
    @AppStorage(TodoListLayout.orderKey) var storedListOrder = ""
    @AppStorage(ListSelection.tasksKey) var storedList = ""
    /// Reihenfolge der Gewohnheiten seit dem Öffnen (`sortHabits`).
    @State var habitOrder: [UUID] = []
    /// Zeilen der Aufgaben-Karte seit dem Öffnen (`sortTasks`).
    @State var shownTasks: TodayAgenda.ShownTasks?
    /// Abhaken von Aufgaben mit Punkten.
    @State var choreActions = ChoreActions()
    @State var pendingChoreUndo: TaskCompletion?
    /// Damit ein Wisch zum Tageswechsel nichts antippt (`unlessSwiping`).
    @State var lastDaySwipe = DaySwipeMoment()

    /// Reihenfolge und Sichtbarkeit der Karten („Karten anpassen“).
    @AppStorage(TodayCardLayout.storageKey) private var cardLayoutData = Data()

    /// Schnellwahl-Mengen; werden in den Einstellungen gepflegt.
    @State var waterFavorites = WaterFavorites.load()

    @State private var healthMetrics: HealthMetrics?
    @State private var healthErrorMessage: String?
    /// Die Health-Freigabe wird erst nach dieser kurzen Erklärung abgefragt.
    @AppStorage("health.introShown") private var healthIntroShown = false
    /// „Später“ blendet die Erklärkarte aus; die Verbindung bleibt im Tageswerte-Abschnitt anbietbar.
    @AppStorage("health.introDeferred") private var healthIntroDeferred = false

    // MARK: - Eingaben

    @Environment(\.vitaAccent) var accent
    let calorieGoal: Int
    let waterGoal: Int
    /// Öffnet die Mahlzeiten des Tages.
    let onOpenMeals: () -> Void
    let onOpenWaterTrend: () -> Void
    let onOpenHealthMetric: (HealthTrendMetric) -> Void
    /// Trägt etwas zu dieser Mahlzeit ein.
    var onAddMeal: (NutritionMealType) -> Void = { _ in }
    var onQuickWater: (Int) -> Void = { _ in }
    var onOtherWater: () -> Void = {}
    var onAddWeight: () -> Void = {}
    /// Namensraum für den Zoom-Übergang zum Verlauf.
    var zoomNamespace: Namespace.ID?
    /// Wechselt den Tag: -1 zurück, +1 vor.
    var onChangeDay: (Int) -> Void = { _ in }
    /// Öffnet „Karten anpassen“.
    var onCustomizeCards: () -> Void = {}
    /// Wechselt in den Tab Gewohnheiten, zum Ansehen oder Anlegen.
    var onOpenHabits: () -> Void = {}
    var onNewHabit: () -> Void = {}
    /// Wechselt in den Tab Aufgaben, wenn möglich zu dieser Liste.
    var onOpenTasks: (UUID?) -> Void = { _ in }

    init(
        selectedDate: Date = .now,
        calorieGoal: Int = 1800,
        waterGoal: Int = 2500,
        onAddMeal: @escaping (NutritionMealType) -> Void = { _ in },
        onQuickWater: @escaping (Int) -> Void = { _ in },
        onOtherWater: @escaping () -> Void = {},
        onAddWeight: @escaping () -> Void = {},
        zoomNamespace: Namespace.ID? = nil,
        onChangeDay: @escaping (Int) -> Void = { _ in },
        onCustomizeCards: @escaping () -> Void = {},
        onOpenHabits: @escaping () -> Void = {},
        onNewHabit: @escaping () -> Void = {},
        onOpenTasks: @escaping (UUID?) -> Void = { _ in },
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
        // Für die Veränderung zählen höchstens die letzten 14 Messungen.
        weights.fetchLimit = 14
        _weightEntries = Query(weights)
        self.onAddMeal = onAddMeal
        self.onQuickWater = onQuickWater
        self.onOtherWater = onOtherWater
        self.onAddWeight = onAddWeight
        self.zoomNamespace = zoomNamespace
        self.onChangeDay = onChangeDay
        self.onCustomizeCards = onCustomizeCards
        self.onOpenHabits = onOpenHabits
        self.onNewHabit = onNewHabit
        self.onOpenTasks = onOpenTasks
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

    /// Beginn des gewählten Tags. Die Uhrzeit in `selectedDate` kann sich ändern,
    /// ohne dass der Tag wechselt.
    var selectedDay: Date { Calendar.current.startOfDay(for: selectedDate) }

    /// Für alle Knöpfe auf den Karten: Endet ein Wisch zum Tageswechsel auf dem
    /// Knopf, auf dem er begann, zählt das nicht als Tipp.
    func unlessSwiping(_ action: @escaping () -> Void) -> () -> Void {
        {
            guard !lastDaySwipe.isRecent else { return }
            action()
        }
    }

    /// Wischen nach rechts zeigt den Vortag, nach links den nächsten Tag.
    private var daySwipe: some Gesture {
        DragGesture(minimumDistance: 40)
            .onChanged { value in
                if isHorizontal(value) { lastDaySwipe.date = .now }
            }
            .onEnded { value in
                guard isHorizontal(value) else { return }
                lastDaySwipe.date = .now
                let horizontal = value.translation.width
                onChangeDay(horizontal > 0 ? -1 : 1)
            }
    }

    private func isHorizontal(_ value: DragGesture.Value) -> Bool {
        abs(value.translation.width) > abs(value.translation.height) * 2
    }

    var body: some View {
        let cards = TodayCardLayout(data: cardLayoutData).visibleCards
        ScrollView {
            VStack(spacing: VitaSpacing.small) {
                VitaRootHeader()
                // Wischen wechselt den Tag nur auf den Karten; der Tagesstreifen
                // darüber blättert selbst durch die Wochen.
                VStack(spacing: VitaSpacing.small) {
                    ForEach(cards) { card in
                        cardView(card)
                    }
                    if cards.isEmpty {
                        allHiddenHint
                    } else {
                        Button("Karten anpassen", systemImage: "rectangle.3.group", action: unlessSwiping(onCustomizeCards))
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
        .choreUndoToast()
        .onAppear(perform: sortEntries)
        .onChange(of: selectedDay) { sortEntries() }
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

            sortEntries()
            // HealthKit kann während der Hintergrundphase neue Werte erhalten.
            // Beim Zurückkehren werden diese Werte deshalb erneut gelesen.
            Task {
                await loadHealthMetrics()
            }
        }
    }

    private func sortEntries() {
        sortHabits()
        sortTasks()
    }

    // MARK: - Karten

    @ViewBuilder
    private func cardView(_ card: TodayCard) -> some View {
        switch card {
        case .calories: foodCard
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
                        Button("Mahlzeiten", systemImage: "fork.knife", action: unlessSwiping(onOpenMeals))
                            .buttonStyle(.vitaTone(.food))
                            .accessibilityIdentifier("overview.hidden.meals")
                    case .water:
                        Button("Wasser eintragen", systemImage: "drop.fill", action: unlessSwiping(onOtherWater))
                            .buttonStyle(.vitaTone(.water))
                    default:
                        Button("Gewicht eintragen", systemImage: "scalemass.fill", action: unlessSwiping(onAddWeight))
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
            tint: accent.link
        ) {
            Button("Karten anpassen", action: unlessSwiping(onCustomizeCards))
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
                    onConnect: unlessSwiping(connectHealth),
                    onMetricTap: { metric in unlessSwiping { onOpenHealthMetric(metric) }() }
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
                Button("Weiter", action: unlessSwiping(connectHealth))
                    .buttonStyle(.vitaProminent)
                Button("Später", action: unlessSwiping { healthIntroDeferred = true })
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

// MARK: - DaySwipeMoment

/// Wann zuletzt waagerecht gewischt wurde. Der Finger endet dabei oft noch auf
/// demselben Knopf, der das sonst als Tipp nähme. Nicht beobachtet, damit das
/// Wischen nichts neu zeichnet.
final class DaySwipeMoment {
    var date = Date.distantPast
    var isRecent: Bool { Date.now.timeIntervalSince(date) < 0.3 }
}

// MARK: - Preview

#Preview("OverviewView") {
    OverviewView()
        .modelContainer(
            for: [WaterEntry.self, NutritionEntry.self, CustomFood.self, WeightEntry.self, Habit.self, HabitCompletion.self, TodoList.self, TodoTask.self],
            inMemory: true
        )
}
