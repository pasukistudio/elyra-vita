import PasukiUI
import SwiftData
import SwiftUI
import UserNotifications

// MARK: - ContentView

/// Zentrale Navigation der App mit gemeinsamer Tagesauswahl und Sheets.
struct ContentView: View {
    // MARK: - Abhängigkeiten

    @Environment(\.modelContext) private var modelContext

    // MARK: - Navigation und Auswahl

    /// Der aktuell aktive Tab.
    @State var selectedSection: AppSection = .overview

    /// Das Datum der gemeinsamen Datumsnavigation.
    @State var selectedDate = Date()

    /// Steuert die Präsentation der Datumsauswahl.
    @State var showingDatePicker = false

    /// Steuert die Präsentation der Ansicht zum Wasser hinzufügen.
    @State var showingAddWater = false

    /// Zählt gespeicherte Wassereinträge und löst die Rückmeldung aus.
    @State private var waterAddedCount = 0

    /// Namensraum für den Zoom von Heute-Karten zum Verlauf.
    @Namespace private var overviewZoom

    /// Steuert die Präsentation der Ansicht zum Gewicht erfassen.
    @State var showingAddWeight = false

    /// Steuert die Präsentation der Ansicht zum Ernährungseintrag.
    /// Die Anfrage trägt Mahlzeit und Scan-Wunsch selbst; getrennte Zustände
    /// kamen im Sheet nicht rechtzeitig an.
    @State var nutritionRequest: NutritionRequest?

    /// Mahlzeitentyp, der aus dem Toolbar-Menü vorgewählt wurde.

    /// Gespeicherte Einstellungen, automatisch von SwiftData beobachtet.
    @Query var userSettings: [UserSettings]

    /// Steuert die Navigation zur SettingsView.
    @State var showingSettings = false

    /// Steuert das Anlegen einer Einkaufsliste aus der Planning-Toolbar.
    @State var showingNewShoppingList = false

    /// Steuert das Anlegen einer To-do-Liste aus der Planning-Toolbar.
    @State var showingNewTodoList = false
    @State var showingNewHabit = false
    @State var selectedPlanningArea: PlanningArea = .habits
    @State private var persistenceErrorMessage: String?
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \Habit.updatedAt, order: .reverse) private var habits: [Habit]
    @Query private var habitCompletions: [HabitCompletion]

    /// Gesundheitstrend, der im Heute-Tab geöffnet ist.
    @State private var overviewMetric: HealthTrendMetric?

    /// Gesundheitstrend, der im Analyse-Tab geöffnet ist.
    @State private var analysisMetric: HealthTrendMetric?
    @State private var selectedHealthMetricDate = Date()

    // MARK: - Ansicht

    var body: some View {
        TabView(selection: $selectedSection) {
            overview
            nutrition
            recipes
            planning
            analysis
        }
        .tint(selectedAccentColor)
        .environment(\.elyraAccentColor, selectedAccentColor)
        .preferredColorScheme(preferredColorScheme)
        .tabBarMinimizeBehavior(.onScrollDown)
        .onReceive(NotificationCenter.default.publisher(for: HabitNotificationAction.openHabitsNotification)) { _ in
            selectedSection = .planning
            selectedPlanningArea = .habits
        }
        .sensoryFeedback(.selection, trigger: selectedDate)
        .sensoryFeedback(.increase, trigger: waterAddedCount)
        .sheet(isPresented: $showingSettings) {
            NavigationStack {
                SettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Fertig") { showingSettings = false }
                        }
                    }
            }
            .tint(selectedAccentColor)
            .environment(\.elyraAccentColor, selectedAccentColor)
            .preferredColorScheme(preferredColorScheme)
        }
        .sheet(isPresented: $showingDatePicker) {
            DatePickerView(
                selectedDate: $selectedDate
            )
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showingAddWater) {
            AddWaterView(
                selectedDate: selectedDate,
                accentColor: selectedAccentColor,
                onAddWater: { amount in
                    addWater(amount, for: selectedDate)
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(.regularMaterial)
        }
        .sheet(isPresented: $showingAddWeight) {
            AddWeightView(
                selectedDate: selectedDate,
                accentColor: selectedAccentColor
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(.regularMaterial)
        }
        .sheet(item: $nutritionRequest) { request in
            AddNutritionEntryView(
                selectedDate: selectedDate,
                accentColor: selectedAccentColor,
                initialMealType: request.mealType,
                startWithScanner: request.scan
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(Color(.systemBackground))
        }
        .onReceive(NotificationCenter.default.publisher(for: .persistenceError)) { notification in
            persistenceErrorMessage = notification.object as? String
        }
        .alert("Änderung konnte nicht gespeichert werden", isPresented: persistenceErrorPresented) {
            Button("OK", role: .cancel) { persistenceErrorMessage = nil }
        } message: {
            Text(persistenceErrorMessage ?? "Bitte versuche es erneut.")
        }
        .task {
            await synchronizeHabitNotifications()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                Task { await synchronizeHabitNotifications() }
            }
        }
    }

    /// Zeigt einen Gesundheitstrend innerhalb des jeweiligen Tab-Verlaufs.
    private func healthTrendView(for metric: HealthTrendMetric) -> some View {
        HealthTrendView(
            metric: metric,
            accentColor: selectedAccentColor,
            referenceDate: selectedHealthMetricDate,
            onAddWater: {
                selectedDate = selectedHealthMetricDate
                showingAddWater = true
            }
        )
    }

    private var persistenceErrorPresented: Binding<Bool> {
        Binding(
            get: { persistenceErrorMessage != nil },
            set: {
                if !$0 {
                    persistenceErrorMessage = nil
                }
            }
        )
    }

    private func synchronizeHabitNotifications() async {
        _ = await HabitNotificationService.synchronize(habits: habits, completions: habitCompletions)
    }

    // MARK: - Tab-Bereiche

    /// Der Übersichts-Tab mit eigenem Navigationsverlauf.
    private var overview: some TabContent<AppSection> {
        Tab(
            String(localized: AppSection.overview.title),
            systemImage: AppSection.overview.icon,
            value: AppSection.overview
        ) {
            NavigationStack {
                OverviewView(
                    selectedDate: selectedDate,
                    calorieGoal: userSettings.first?.calorieGoal ?? 1800,
                    waterGoal: userSettings.first?.waterGoalML ?? 2500,
                    accentColor: selectedAccentColor,
                    userName: userSettings.first?.name ?? "",
                    onAddMeal: { handleToolbarAction(.meal) },
                    onQuickWater: { addWater($0, for: selectedDate) },
                    onOtherWater: { showingAddWater = true },
                    onAddWeight: { showingAddWeight = true },
                    zoomNamespace: overviewZoom,
                    onChangeDay: { moveSelectedDate(by: $0) },
                    onOpenWaterTrend: {
                        overviewMetric = .water
                        selectedHealthMetricDate = selectedDate
                    },
                    onOpenHealthMetric: { metric in
                        overviewMetric = metric
                        selectedHealthMetricDate = selectedDate
                    }
                )
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { dayToolbar(menuActions: SharedToolbarAction.overview) }
                .navigationDestination(item: $overviewMetric) { metric in
                    healthTrendView(for: metric)
                        .navigationTransition(.zoom(sourceID: metric, in: overviewZoom))
                }
            }
        }
    }

    /// Der Ernährungs-Tab mit eigenem Navigationsverlauf.
    private var nutrition: some TabContent<AppSection> {
        Tab(
            String(localized: AppSection.nutrition.title),
            systemImage: AppSection.nutrition.icon,
            value: AppSection.nutrition
        ) {
            NavigationStack {
                NutritionView(
                    selectedDate: selectedDate,
                    calorieGoal: userSettings.first?.calorieGoal ?? 1800,
                    accentColor: selectedAccentColor,
                    onAddEntry: { mealType, scan in
                        nutritionRequest = NutritionRequest(mealType: mealType, scan: scan)
                    }
                )
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { dayToolbar(menuActions: SharedToolbarAction.nutrition) }
            }
        }
    }

    /// Der Planungs-Tab mit eigenem Navigationsverlauf.
    private var planning: some TabContent<AppSection> {
        Tab(
            String(localized: AppSection.planning.title),
            systemImage: AppSection.planning.icon,
            value: AppSection.planning
        ) {
            NavigationStack {
                PlanningView(
                    selectedArea: $selectedPlanningArea,
                    showingNewList: $showingNewShoppingList,
                    showingNewTodoList: $showingNewTodoList,
                    showingNewHabit: $showingNewHabit
                )
                .navigationTitle("Planung")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { planningToolbar }
            }
        }
    }

    /// Der Rezept-Tab mit eigenem Navigationsverlauf.
    private var recipes: some TabContent<AppSection> {
        Tab(
            String(localized: AppSection.recipes.title),
            systemImage: AppSection.recipes.icon,
            value: AppSection.recipes
        ) {
            NavigationStack {
                RecipesView()
            }
        }
    }

    /// Der Analyse-Tab mit eigenem Navigationsverlauf.
    private var analysis: some TabContent<AppSection> {
        Tab(
            String(localized: AppSection.analysis.title),
            systemImage: AppSection.analysis.icon,
            value: AppSection.analysis
        ) {
            NavigationStack {
                AnalysisView(
                    accentColor: selectedAccentColor,
                    calorieGoal: userSettings.first?.calorieGoal ?? 1800,
                    waterGoal: userSettings.first?.waterGoalML ?? 2500,
                    onOpenMetric: { metric in
                        analysisMetric = metric
                        selectedHealthMetricDate = .now
                    }
                )
                .navigationTitle("Analyse")
                .navigationBarTitleDisplayMode(.large)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showingSettings = true } label: {
                            Image(systemName: "person.crop.circle")
                        }
                        .accessibilityLabel("Profil und Einstellungen")
                    }
                }
                .navigationDestination(item: $analysisMetric) { healthTrendView(for: $0) }
            }
        }
    }

    // MARK: - Datumsnavigation

    /// Zeigt fuer bekannte Tage einen kurzen Namen an.
    var dateTitle: String {
        let calendar = Calendar.current

        if calendar.isDateInToday(selectedDate) {
            return "Heute"
        }

        if calendar.isDateInTomorrow(selectedDate) {
            return "Morgen"
        }

        if calendar.isDateInYesterday(selectedDate) {
            return "Gestern"
        }

        return selectedDate.formatted(
            .dateTime
                .day()
                .month(.wide)
                .year()
                .locale(Locale(identifier: "de_DE"))
        )
    }

    /// Verschiebt das ausgewaehlte Datum um eine Anzahl von Tagen.
    /// Negative Werte gehen zurueck, positive Werte gehen voraus.
    func moveSelectedDate(by days: Int) {
        guard let newDate = Calendar.current.date(
            byAdding: .day,
            value: days,
            to: selectedDate
        ) else {
            return
        }

        selectedDate = newDate
    }

    // MARK: - Wasser speichern

    /// Speichert den Eintrag am ausgewählten Tag mit der aktuellen Uhrzeit.
    private func addWater(_ amount: Int, for day: Date) {
        guard amount > 0 else {
            return
        }

        let now = Date()
        let calendar = Calendar.current
        let entryDate = calendar.date(
            bySettingHour: calendar.component(.hour, from: now),
            minute: calendar.component(.minute, from: now),
            second: calendar.component(.second, from: now),
            of: day
        ) ?? day

        let entry = WaterEntry(date: entryDate, amount: amount)
        modelContext.insert(entry)

        PersistenceErrorReporter.save(modelContext, operation: "Wassereintrag speichern")
        WaterHealthWriter.shared.scheduleWrite(entry)
        waterAddedCount += 1
    }
}

// MARK: - NutritionRequest

/// Wunsch, den Dialog „Mahlzeit“ zu öffnen, mit Mahlzeit und Scan-Wunsch.
struct NutritionRequest: Identifiable {
    let id = UUID()
    let mealType: NutritionMealType
    let scan: Bool
}
