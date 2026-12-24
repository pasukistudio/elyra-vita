import Combine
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

    /// Tag, an dem die App zuletzt aktiv war; für den Wechsel über Mitternacht.
    @State private var lastActiveDate = Date()

    /// Steuert die Präsentation der Datumsauswahl.
    @State var showingDatePicker = false

    /// Steuert das Blatt „Karten anpassen“ auf Heute.
    @State var showingTodayCards = false

    /// Steuert die Präsentation der Ansicht zum Wasser hinzufügen.
    @State var showingAddWater = false

    /// Zählt gespeicherte Wassereinträge und löst die Rückmeldung aus.
    @State private var waterAddedCount = 0

    /// Namensraum für den Zoom von Heute-Karten zum Verlauf.
    @Namespace private var overviewZoom
    @Namespace private var analysisZoom

    /// Steuert die Präsentation der Ansicht zum Gewicht erfassen.
    @State var showingAddWeight = false

    /// Steuert die Präsentation der Ansicht zum Ernährungseintrag.
    /// Die Anfrage trägt Mahlzeit und Scan-Wunsch selbst; getrennte Zustände
    /// kamen im Sheet nicht rechtzeitig an.
    @State var nutritionRequest: NutritionRequest?

    /// Gespeicherte Einstellungen, automatisch von SwiftData beobachtet.
    @Query var userSettings: [UserSettings]

    /// Steuert die Navigation zur SettingsView.
    @State var showingSettings = false

    /// Steuert das Anlegen einer Einkaufsliste aus der Planning-Toolbar.
    @State var showingNewShoppingList = false

    /// Steuert das Anlegen einer To-do-Liste aus der Planning-Toolbar.
    @State var showingNewTodoList = false
    @State var showingNewHabit = false
    /// Blatt „Listen ordnen“ der Aufgaben.
    @State var showingTodoListOrder = false
    @State var selectedPlanningArea: PlanningArea = .habits

    /// Verlauf im Tab Planen; wird geleert, wenn ein Bereich von außen geöffnet wird.
    @State private var planningPath: [PlanningRoute] = []

    /// Bearbeitungsmodus der Gewohnheiten-Liste (Reihenfolge ändern).
    @State var habitsEditMode: EditMode = .inactive

    /// Bereich im Tab „Essen“: Tagebuch oder Rezepte.
    @State var selectedFoodArea: FoodArea = .diary

    /// Steuert das Blatt „Erfassen“ hinter dem abgesetzten Tab.
    @State var showingCapture = false

    /// Gewählte Schnellaktion; läuft erst, wenn das Blatt geschlossen ist,
    /// damit der nächste Dialog nicht auf ein offenes Blatt trifft.
    @State private var pendingCapture: CaptureAction?

    /// Favorit, der aus „Erfassen“ mit Mengenabfrage gebucht wird.
    @State private var favoriteRequest: NutritionFood?

    /// Blatt „Gewohnheiten“ aus „Erfassen“: abhaken, ohne die Seite zu wechseln.
    @State private var showingHabitCheck = false

    /// Aus dem Gewohnheiten-Blatt gewünscht: Planen › Gewohnheiten öffnen
    /// (`true`: dort gleich eine neue anlegen). Läuft nach dem Schließen.
    @State private var pendingHabitsPage: Bool?
    @State private var persistenceErrorMessage: String?
    /// Einladung aus einem Link; das Blatt fragt vor dem Beitreten nach.
    @State private var invitationRequest: InvitationRequest?
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \Habit.updatedAt, order: .reverse) var habits: [Habit]
    /// Nur für die Kopfzeile: Ordnen lohnt erst ab zwei Aufgabenlisten.
    @Query var todoLists: [TodoList]

    /// Gesundheitstrend, der im Heute-Tab geöffnet ist.
    @State private var overviewMetric: HealthTrendMetric?

    /// Gesundheitstrend, der im Analyse-Tab geöffnet ist.
    @State private var analysisMetric: HealthTrendMetric?
    /// Zeitraum, mit dem der Verlauf aus der Analyse startet.
    @State private var analysisTrendRange: HealthTrendRange = .week
    @State private var selectedHealthMetricDate = Date()

    // MARK: - Ansicht

    var body: some View {
        TabView(selection: tabSelection) {
            overview
            nutrition
            planning
            analysis
            capture
        }
        .tint(selectedAccentTint)
        .environment(\.elyraAccentColor, selectedAccentColor)
        .preferredColorScheme(preferredColorScheme)
        // Das Einklappen beim Scrollen kam laut Test nicht zuverlässig zurück; die Leiste bleibt stehen.
        .tabBarMinimizeBehavior(.never)
        // Der Abgleich fragt nur dort oft nach, wo Daten anderer zu sehen sind.
        .onChange(of: syncFreshness, initial: true) { _, new in SyncCoordinator.shared.show(new) }
        // Wer den Einkauf ansieht, braucht dazu keine Mitteilung.
        .modifier(ListNewsVisibilityModifier(
            isSelected: selectedSection == .planning && selectedPlanningArea == .shopping
        ))
        // Kaltstart über eine Mitteilung: der Wunsch kam vor dieser Ansicht an.
        .onAppear(perform: openRequestedPlanning)
        .onReceive(NotificationCenter.default.publisher(for: HabitNotificationAction.openPlanningNotification)) { _ in
            openRequestedPlanning()
        }
        .sensoryFeedback(.selection, trigger: selectedDate)
        // Auffangnetz: Auf den gewählten Tag wird gebucht, er liegt nie nach heute.
        .onChange(of: selectedDate) { _, newDate in
            if !BookingLimit.allows(day: newDate) { selectedDate = .now }
        }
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
            .tint(selectedAccentTint)
            .environment(\.elyraAccentColor, selectedAccentColor)
            .preferredColorScheme(preferredColorScheme)
        }
        .sheet(isPresented: $showingCapture, onDismiss: runPendingCapture) {
            CaptureView(
                selectedDate: selectedDate,
                waterFavorites: WaterFavorites.load(),
                waterGoal: userSettings.first?.waterGoalML ?? 2500
            ) { action in
                pendingCapture = action
                showingCapture = false
            }
            .vitaSheet([.medium, .large])
            .tint(selectedAccentTint)
            .environment(\.elyraAccentColor, selectedAccentColor)
            .preferredColorScheme(preferredColorScheme)
        }
        .sheet(isPresented: $showingDatePicker) {
            PasukiDatePickerSheet(
                selectedDate: $selectedDate,
                title: "Datum auswählen",
                confirmationTitle: "Fertig",
                latestDate: .now
            )
            .tint(selectedAccentTint)
            .environment(\.elyraAccentColor, selectedAccentColor)
            .preferredColorScheme(preferredColorScheme)
            .vitaSheet([.medium])
        }
        .sheet(isPresented: $showingAddWater) {
            AddWaterView(
                selectedDate: selectedDate,
                onAddWater: { amount in
                    addWater(amount, for: selectedDate)
                }
            )
            .vitaSheet([.medium, .large])
            .environment(\.elyraAccentColor, selectedAccentColor)
        }
        .sheet(isPresented: $showingAddWeight) {
            AddWeightView(
                selectedDate: selectedDate
            )
            .vitaSheet([.medium, .large])
            .environment(\.elyraAccentColor, selectedAccentColor)
        }
        .sheet(item: $nutritionRequest) { request in
            AddNutritionEntryView(
                selectedDate: selectedDate,
                initialMealType: request.mealType,
                startWithScanner: request.scan,
                startWithSearch: request.focusSearch
            )
            // Mit Tastatur gleich groß, sonst springt das Blatt beim Fokus.
            .vitaSheet(request.focusSearch ? [.large] : [.medium, .large])
            .environment(\.elyraAccentColor, selectedAccentColor)
        }
        .sheet(isPresented: $showingHabitCheck, onDismiss: runPendingHabitsPage) {
            HabitCheckSheet(selectedDate: selectedDate) { createNew in
                pendingHabitsPage = createNew
                showingHabitCheck = false
            }
            .vitaSheet([.medium, .large])
            .tint(selectedAccentTint)
            .environment(\.elyraAccentColor, selectedAccentColor)
            .preferredColorScheme(preferredColorScheme)
        }
        .sheet(item: $favoriteRequest) { food in
            FavoriteQuickAddView(
                selectedDate: selectedDate,
                food: food
            )
            .vitaSheet([.large])
            .environment(\.elyraAccentColor, selectedAccentColor)
        }
        .sheet(item: $invitationRequest) { request in
            InvitationJoinView(code: request.code)
                .tint(selectedAccentTint)
                .environment(\.elyraAccentColor, selectedAccentColor)
                .preferredColorScheme(preferredColorScheme)
        }
        // Einladungslinks (Universal Link). Fremde Links werden still übergangen.
        .onOpenURL(perform: openInvitation)
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            if let url = activity.webpageURL { openInvitation(url) }
        }
        #if DEBUG
        // Ohne Associated Domains kommt im Simulator kein Universal Link an:
        // -debugInvitationLink <Link> beim Start spielt ihn nach.
        .task {
            if let link = UserDefaults.standard.string(forKey: "debugInvitationLink"), let url = URL(string: link) {
                openInvitation(url)
            }
        }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: .persistenceError)) { notification in
            persistenceErrorMessage = notification.object as? String
        }
        .vitaMessageAlert("Änderung konnte nicht gespeichert werden", message: $persistenceErrorMessage, fallback: "Bitte versuche es erneut.")
        .task {
            await synchronizeHabitNotifications()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                followDayChange()
                Task { await synchronizeHabitNotifications() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            followDayChange()
        }
    }

    private var syncFreshness: SyncFreshness {
        .of(
            section: selectedSection,
            showsRecipes: selectedFoodArea == .recipes,
            sharesTasks: todoLists.contains { !$0.isArchived && SharedLists.isShared($0.id) },
            sharesRecipes: !SyncCoordinator.shared.recipeHouseholds.isEmpty
        )
    }

    /// Zeigt einen Gesundheitstrend innerhalb des jeweiligen Tab-Verlaufs.
    private func healthTrendView(for metric: HealthTrendMetric, range: HealthTrendRange = .week) -> some View {
        HealthTrendView(
            metric: metric,
            referenceDate: selectedHealthMetricDate,
            range: range,
            onAddWater: {
                selectedDate = selectedHealthMetricDate
                showingAddWater = true
            },
            onAddWeight: {
                selectedDate = selectedHealthMetricDate
                showingAddWeight = true
            }
        )
    }

    /// Fängt den Erfassen-Tab ab: Er öffnet ein Blatt, der aktuelle Tab bleibt.
    private var tabSelection: Binding<AppSection> {
        Binding(
            get: { selectedSection },
            set: { newValue in
                if newValue == .capture {
                    showingCapture = true
                } else {
                    selectedSection = newValue
                }
            }
        )
    }

    private func followDayChange() {
        let now = Date()
        selectedDate = DayRollover.selectedDate(selectedDate, lastActive: lastActiveDate, now: now)
        lastActiveDate = now
    }

    /// Führt die im Blatt „Erfassen“ gewählte Aktion aus.
    private func runPendingCapture() {
        guard let action = pendingCapture else { return }
        pendingCapture = nil
        switch action {
        case .meal:
            nutritionRequest = NutritionRequest(mealType: .suggested(), scan: false)
        case .scan:
            nutritionRequest = NutritionRequest(mealType: .suggested(), scan: true)
        case .water:
            showingAddWater = true
        case let .quickWater(amount):
            addWater(amount, for: selectedDate)
        case .weight:
            showingAddWeight = true
        case .habits:
            showingHabitCheck = true
        case let .favorite(food):
            favoriteRequest = food
        }
    }

    /// Öffnet nach dem Gewohnheiten-Blatt die Seite, auf Wunsch mit neuer Gewohnheit.
    private func runPendingHabitsPage() {
        guard let createNew = pendingHabitsPage else { return }
        pendingHabitsPage = nil
        openPlanning(.habits)
        if createNew { showingNewHabit = true }
    }

    /// Zeigt einen Bereich in Planen. Eine dort offene Liste wird geschlossen,
    /// sonst bliebe sie vorn und der Bereich wäre nicht zu sehen.
    private func openRequestedPlanning() {
        if let area = NotificationRoute.take() { openPlanning(area) }
    }

    /// Zeigt die Einladung aus einem Link. Offene Blätter schließen zuerst,
    /// sonst kann SwiftUI kein weiteres zeigen. Der Code wird nicht protokolliert.
    private func openInvitation(_ url: URL) {
        guard let code = InvitationLink.code(from: url) else { return }
        let sheetWasOpen = showingSettings || showingCapture || showingDatePicker || showingAddWater
            || showingAddWeight || nutritionRequest != nil || showingHabitCheck || favoriteRequest != nil
            || showingTodayCards || invitationRequest != nil
        showingSettings = false
        showingCapture = false
        showingDatePicker = false
        showingAddWater = false
        showingAddWeight = false
        nutritionRequest = nil
        showingHabitCheck = false
        favoriteRequest = nil
        showingTodayCards = false
        invitationRequest = nil
        Task {
            // Beim Kaltstart kommt der Link, bevor das Fenster steht; ein sofort
            // gezeigtes Blatt ginge verloren. Ein offenes Blatt braucht länger.
            try? await Task.sleep(for: .milliseconds(sheetWasOpen ? 700 : 400))
            invitationRequest = InvitationRequest(code: code)
        }
    }

    private func openPlanning(_ area: PlanningArea) {
        selectedSection = .planning
        selectedPlanningArea = area
        planningPath.removeAll()
    }

    /// Hakt zuerst Gewohnheiten mit erreichtem Health-Ziel ab, damit für sie
    /// keine Erinnerung mehr kommt, und plant dann die Mitteilungen neu.
    private func synchronizeHabitNotifications() async {
        await HabitAutoCheckService.shared.refresh(in: modelContext)
        await HabitNotificationService.reschedule(in: modelContext)
    }

    // MARK: - Tab-Bereiche

    /// Der Heute-Tab mit eigenem Navigationsverlauf.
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
                    onAddMeal: { nutritionRequest = NutritionRequest(mealType: .suggested(), scan: false) },
                    onQuickWater: { addWater($0, for: selectedDate) },
                    onOtherWater: { showingAddWater = true },
                    onAddWeight: { showingAddWeight = true },
                    zoomNamespace: overviewZoom,
                    onChangeDay: { moveSelectedDate(by: $0) },
                    onCustomizeCards: { showingTodayCards = true },
                    onOpenWaterTrend: {
                        overviewMetric = .water
                        selectedHealthMetricDate = selectedDate
                    },
                    onOpenHealthMetric: { metric in
                        overviewMetric = metric
                        selectedHealthMetricDate = selectedDate
                    }
                )
                .vitaTabHeader(headerDayTitle)
                .vitaRootHeader {
                    HStack {
                        Text(overviewSubtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .accessibilityIdentifier("overview.greeting")
                        Spacer(minLength: VitaSpacing.small)
                        if !Calendar.current.isDateInToday(selectedDate) {
                            Button("Heute") {
                                withAnimation(.snappy) { selectedDate = .now }
                            }
                            .font(.subheadline.weight(.semibold))
                            .accessibilityLabel("Zu heute springen")
                            .accessibilityIdentifier("toolbar.today")
                        }
                    }
                    .frame(minHeight: 32)
                    dayStrip
                }
                .toolbar { overviewToolbar }
                .sheet(isPresented: $showingTodayCards) {
                    TodayCardsSheet()
                        .tint(selectedAccentTint)
                        .environment(\.elyraAccentColor, selectedAccentColor)
                        .preferredColorScheme(preferredColorScheme)
                }
                .navigationDestination(item: $overviewMetric) { metric in
                    healthTrendView(for: metric)
                        .navigationTransition(.zoom(sourceID: metric, in: overviewZoom))
                }
            }
            .vitaUndoToast()
        }
    }

    /// Der Essen-Tab mit Tagebuch und Rezepten unter einem Umschalter.
    private var nutrition: some TabContent<AppSection> {
        Tab(
            String(localized: AppSection.nutrition.title),
            systemImage: AppSection.nutrition.icon,
            value: AppSection.nutrition
        ) {
            NavigationStack {
                Group {
                    switch selectedFoodArea {
                    case .diary:
                        NutritionView(
                            selectedDate: selectedDate,
                            calorieGoal: userSettings.first?.calorieGoal ?? 1800,
                            onAddEntry: { mealType, scan in
                                nutritionRequest = NutritionRequest(mealType: mealType, scan: scan)
                            },
                            onSearch: {
                                nutritionRequest = NutritionRequest(mealType: .suggested(), scan: false, focusSearch: true)
                            }
                        )
                        .toolbar { dayToolbar }
                    case .recipes:
                        RecipesView(onProfile: { showingSettings = true })
                    }
                }
                .vitaTabHeader("Essen")
                .vitaRootHeader {
                    Picker("Bereich", selection: $selectedFoodArea) {
                        ForEach(FoodArea.allCases) { area in
                            Text(area.title).tag(area)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("nutrition.areaPicker")
                    if selectedFoodArea == .diary {
                        dayStrip
                    }
                }
            }
            .vitaUndoToast()
            // „Gegessen“ aus einem Rezept bucht auf den im Tagebuch gewählten Tag.
            .environment(\.bookingDay, selectedDate)
        }
    }

    /// Der Planen-Tab mit Gewohnheiten, Aufgaben und Einkauf.
    private var planning: some TabContent<AppSection> {
        Tab(
            String(localized: AppSection.planning.title),
            systemImage: AppSection.planning.icon,
            value: AppSection.planning
        ) {
            NavigationStack(path: $planningPath) {
                PlanningView(
                    selectedArea: $selectedPlanningArea,
                    showingNewList: $showingNewShoppingList,
                    showingNewTodoList: $showingNewTodoList,
                    showingNewHabit: $showingNewHabit,
                    showingTodoListOrder: $showingTodoListOrder
                )
                .environment(\.editMode, $habitsEditMode)
                .onChange(of: selectedPlanningArea) { habitsEditMode = .inactive }
                .vitaTabHeader("Planen")
                .vitaRootHeader {
                    Picker("Planungsbereich", selection: $selectedPlanningArea) {
                        ForEach(PlanningArea.allCases) { area in
                            Text(area.title).tag(area)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("planning.areaPicker")
                }
                .toolbar { planningToolbar }
            }
            .vitaUndoToast()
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
                    calorieGoal: userSettings.first?.calorieGoal ?? 1800,
                    waterGoal: userSettings.first?.waterGoalML ?? 2500,
                    zoomNamespace: analysisZoom,
                    onOpenMetric: { metric, range in
                        analysisTrendRange = HealthTrendRange(range)
                        analysisMetric = metric
                        selectedHealthMetricDate = .now
                    }
                )
                .toolbar { profileToolbar }
                .navigationDestination(item: $analysisMetric) { metric in
                    healthTrendView(for: metric, range: analysisTrendRange)
                        .navigationTransition(.zoom(sourceID: metric, in: analysisZoom))
                }
            }
            .vitaUndoToast()
        }
    }

    /// Abgesetzter Tab rechts: öffnet nur das Blatt „Erfassen“.
    private var capture: some TabContent<AppSection> {
        Tab(
            String(localized: AppSection.capture.title),
            systemImage: AppSection.capture.icon,
            value: AppSection.capture,
            role: captureRole
        ) {
            Color.clear
        }
    }

    /// Die Rolle, die den Tab einzeln neben die Leiste setzt. Seit iOS 27
    /// steht der Such-Tab wieder mit in der Leiste.
    private var captureRole: TabRole {
        if #available(iOS 27.0, *) {
            return .prominent
        }
        return .search
    }

    /// Tagesstreifen für Heute und das Tagebuch; beide teilen den Tag.
    private var dayStrip: some View {
        DayStrip(
            selectedDate: $selectedDate,
            title: dateTitle,
            onPickDate: { showingDatePicker = true }
        )
    }

    // MARK: - Datumsnavigation

    /// Ausgeschriebenes Datum, z. B. „Donnerstag, 11. Dezember“.
    var fullDateText: String {
        let format = Date.FormatStyle.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "de_DE"))
        let calendar = Calendar.current
        let sameYear = calendar.component(.year, from: selectedDate) == calendar.component(.year, from: .now)
        return selectedDate.formatted(sameYear ? format : format.year())
    }

    /// Titel auf Heute: „Heute“, „Gestern“, „Morgen“ oder kurz der Tag („9. Dezember“);
    /// Wochentag und Jahr stehen im Untertitel.
    var headerDayTitle: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(selectedDate) || calendar.isDateInYesterday(selectedDate)
            || calendar.isDateInTomorrow(selectedDate) {
            return dateTitle
        }
        // Kurz („7. Dez.“), weil der Titel neben den Knöpfen steht; die Zeile
        // darunter zeigt das Datum ausgeschrieben.
        return selectedDate.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "de_DE")))
    }

    /// Zeile unter dem Titel auf Heute: Begrüßung am heutigen Tag, sonst das Datum.
    var overviewSubtitle: String {
        guard Calendar.current.isDateInToday(selectedDate) else { return fullDateText }
        let greeting = switch Calendar.current.component(.hour, from: .now) {
        case 5 ..< 11: "Guten Morgen"
        case 11 ..< 18: "Hallo"
        default: "Guten Abend"
        }
        let name = userSettings.first?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let salutation = name.isEmpty ? greeting : "\(greeting), \(name)"
        return salutation
    }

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
    /// Negative Werte gehen zurueck, positive Werte hoechstens bis heute:
    /// Auf diesen Tag wird gebucht, und Buchungen in der Zukunft gibt es nicht.
    func moveSelectedDate(by days: Int) {
        guard let newDate = Calendar.current.date(
            byAdding: .day,
            value: days,
            to: selectedDate
        ) else {
            return
        }

        selectedDate = BookingLimit.clamped(day: newDate)
    }

    // MARK: - Wasser speichern

    /// Speichert den Eintrag am ausgewählten Tag mit der aktuellen Uhrzeit.
    private func addWater(_ amount: Int, for day: Date) {
        guard amount > 0 else {
            return
        }

        // Nie in der Zukunft (`BookingLimit`): ein späterer Tag bucht auf heute.
        let entry = WaterEntry(date: BookingDay.timestamp(on: day), amount: amount)
        modelContext.insert(entry)

        // Nach einem Fehler ist der Eintrag zurückgerollt: kein Health-Eintrag, keine Haptik.
        guard PersistenceErrorReporter.save(modelContext, operation: "Wassereintrag speichern") else { return }
        WaterHealthWriter.shared.scheduleWrite(entry)
        waterAddedCount += 1
        let context = modelContext
        // An einem anderen Tag als heute steht der Tag dabei („· Morgen“).
        VitaUndoToast.shared.show(
            BookingDayTitle.title("\(VitaFormat.water(amount)) hinzugefügt", for: day),
            systemImage: "drop.fill",
            color: VitaPalette.water,
            announcement: "\(amount) Milliliter Wasser hinzugefügt"
        ) {
            WaterUndo.remove(entry, in: context)
        }
    }
}

// MARK: - WaterUndo

/// Nimmt eine eben gebuchte Wassermenge zurück, auch in Apple Health.
@MainActor
enum WaterUndo {
    static func remove(_ entry: WaterEntry, in context: ModelContext) {
        // Inzwischen anderswo gelöscht: nichts zu tun.
        guard entry.modelContext != nil, !entry.isDeleted else { return }
        let id = entry.id
        context.delete(entry)
        guard PersistenceErrorReporter.save(context, operation: "Wassereintrag zurücknehmen") else { return }
        WaterHealthWriter.shared.scheduleRemove(id: id)
    }
}

// MARK: - NutritionRequest

/// Wunsch, den Dialog „Mahlzeit“ zu öffnen, mit Mahlzeit und Scan-Wunsch.
struct NutritionRequest: Identifiable {
    let id = UUID()
    let mealType: NutritionMealType
    let scan: Bool
    /// Über das Suchfeld geöffnet: die Suche im Blatt bekommt gleich den Fokus.
    var focusSearch = false
}
