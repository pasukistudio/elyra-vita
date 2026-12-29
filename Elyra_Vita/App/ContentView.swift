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

    /// Gewählter Tab und die offenen Unterseiten.
    @State var navigation = AppNavigation()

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
    @Namespace private var historyZoom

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

    /// Steuert das Anlegen der ersten Gewohnheit von Heute aus.
    @State private var showingFirstHabit = false

    /// Mitteilung zum Einkauf, deren Liste nach dem nächsten Abgleich noch
    /// einmal gesucht wird: Der neue Artikel kommt oft erst damit an.
    @State private var pendingTarget: PendingTarget?
    /// Im Eingabefeld des Einkaufs steht noch Text.
    @State private var hasShoppingDraft = false

    @State private var persistenceErrorMessage: String?
    /// Einladung aus einem Link; das Blatt fragt vor dem Beitreten nach.
    @State private var invitationRequest: InvitationRequest?
    @Environment(\.scenePhase) private var scenePhase
    @Query private var todoLists: [TodoList]

    /// Tag, bis zu dem ein geöffneter Trend zeigt.
    @State private var selectedHealthMetricDate = Date()

    // MARK: - Ansicht

    var body: some View {
        TabView(selection: $navigation.section) {
            overview
            habitsTab
            tasks
            recipes
            shopping
        }
        .vitaAppearance(selectedAccent, colorScheme: preferredColorScheme)
        // Das Einklappen beim Scrollen kam laut Test nicht zuverlässig zurück; die Leiste bleibt stehen.
        .tabBarMinimizeBehavior(.never)
        // Der Abgleich fragt nur dort oft nach, wo Daten anderer zu sehen sind.
        .onChange(of: syncFreshness, initial: true) { _, new in SyncCoordinator.shared.show(new) }
        // Wer den Einkauf ansieht, braucht dazu keine Mitteilung.
        .modifier(ListNewsVisibilityModifier(
            isSelected: navigation.section == .shopping
        ))
        // Kaltstart über eine Mitteilung: der Wunsch kam vor dieser Ansicht an.
        .onAppear(perform: openRequestedSection)
        .onReceive(NotificationCenter.default.publisher(for: HabitNotificationAction.openSectionNotification)) { _ in
            openRequestedSection()
        }
        .onChange(of: SyncCoordinator.shared.lastSyncAt) { selectPendingTarget() }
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
            .vitaAppearance(selectedAccent, colorScheme: preferredColorScheme)
        }
        .sheet(isPresented: $showingDatePicker) {
            PasukiDatePickerSheet(
                selectedDate: $selectedDate,
                title: "Datum auswählen",
                confirmationTitle: "Fertig",
                latestDate: .now
            )
            .vitaAppearance(selectedAccent, colorScheme: preferredColorScheme)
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
            .vitaAppearance(selectedAccent, colorScheme: preferredColorScheme)
        }
        .sheet(isPresented: $showingAddWeight) {
            AddWeightView(
                selectedDate: selectedDate
            )
            .vitaSheet([.medium, .large])
            .vitaAppearance(selectedAccent, colorScheme: preferredColorScheme)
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
            .vitaAppearance(selectedAccent, colorScheme: preferredColorScheme)
        }
        .sheet(item: $invitationRequest) { request in
            InvitationJoinView(code: request.code)
                .vitaAppearance(selectedAccent, colorScheme: preferredColorScheme)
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
            section: navigation.section,
            sharesTasks: todoLists.contains { !$0.isArchived && SharedLists.isShared($0.id) },
            sharesRecipes: !SyncCoordinator.shared.recipeHouseholds.isEmpty
        )
    }

    /// Zeigt einen Gesundheitstrend, von Heute oder aus dem Verlauf geöffnet.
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

    private func followDayChange() {
        let now = Date()
        selectedDate = DayRollover.selectedDate(selectedDate, lastActive: lastActiveDate, now: now)
        lastActiveDate = now
    }

    /// Zeigt den Bereich und die Liste, die eine angetippte Mitteilung meint.
    private func openRequestedSection() {
        guard let target = NotificationRoute.take() else { return }
        let selection = target.selectList(in: modelContext)
        navigation.open(target.section)
        guard target.section == .shopping else {
            pendingTarget = nil
            return
        }
        // Ein Abgleich, der schon läuft, kennt das Neue vielleicht noch nicht.
        pendingTarget = PendingTarget(target: target, selection: selection, runs: SyncCoordinator.shared.isSyncing ? 2 : 1)
        Task { await SyncCoordinator.shared.syncSoon() }
    }

    /// Nur, solange niemand selbst eine andere Liste gewählt hat oder gerade
    /// etwas eintippt: Der Wechsel leert das Feld.
    private func selectPendingTarget() {
        guard var pending = pendingTarget else { return }
        pendingTarget = nil
        let stored = UserDefaults.standard.string(forKey: ListSelection.shoppingKey) ?? ""
        guard stored == pending.selection, !hasShoppingDraft else { return }
        pending.selection = pending.target.selectList(in: modelContext)
        pending.runs -= 1
        if pending.runs > 0 { pendingTarget = pending }
    }

    /// Zeigt die Einladung aus einem Link. Offene Blätter schließen zuerst,
    /// sonst kann SwiftUI kein weiteres zeigen. Der Code wird nicht protokolliert.
    private func openInvitation(_ url: URL) {
        guard let code = InvitationLink.code(from: url) else { return }
        let sheetWasOpen = showingSettings || showingDatePicker || showingAddWater || showingAddWeight
            || nutritionRequest != nil || showingTodayCards || showingFirstHabit || invitationRequest != nil
        showingSettings = false
        showingDatePicker = false
        showingAddWater = false
        showingAddWeight = false
        nutritionRequest = nil
        showingTodayCards = false
        showingFirstHabit = false
        invitationRequest = nil
        Task {
            // Beim Kaltstart kommt der Link, bevor das Fenster steht; ein sofort
            // gezeigtes Blatt ginge verloren. Ein offenes Blatt braucht länger.
            try? await Task.sleep(for: .milliseconds(sheetWasOpen ? 700 : 400))
            invitationRequest = InvitationRequest(code: code)
        }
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
            NavigationStack(path: $navigation.overview) {
                OverviewView(
                    selectedDate: selectedDate,
                    calorieGoal: userSettings.first?.calorieGoal ?? 1800,
                    waterGoal: userSettings.first?.waterGoalML ?? 2500,
                    onAddMeal: { nutritionRequest = NutritionRequest(mealType: $0, scan: false) },
                    onQuickWater: { addWater($0, for: selectedDate) },
                    onOtherWater: { showingAddWater = true },
                    onAddWeight: { showingAddWeight = true },
                    zoomNamespace: overviewZoom,
                    onChangeDay: { moveSelectedDate(by: $0) },
                    onCustomizeCards: { showingTodayCards = true },
                    onOpenHabits: { navigation.open(.habits) },
                    onNewHabit: { showingFirstHabit = true },
                    onOpenTasks: openTasks,
                    onOpenMeals: { navigation.show(.meals) },
                    onOpenWaterTrend: { openTrend(.water) },
                    onOpenHealthMetric: { openTrend($0) }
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
                            todayButton
                                .font(.subheadline.weight(.semibold))
                        }
                        calendarButton
                            .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                    }
                    dayStrip
                }
                .toolbar { overviewToolbar }
                .sheet(isPresented: $showingTodayCards) {
                    TodayCardsSheet()
                        .vitaAppearance(selectedAccent, colorScheme: preferredColorScheme)
                }
                .sheet(isPresented: $showingFirstHabit) {
                    HabitEditorView()
                        .vitaSheet([.large])
                        .vitaAppearance(selectedAccent, colorScheme: preferredColorScheme)
                }
                .navigationDestination(for: OverviewRoute.self, destination: overviewPage)
            }
            .vitaUndoToast()
        }
    }

    @ViewBuilder
    private func overviewPage(_ route: OverviewRoute) -> some View {
        switch route {
        case .meals:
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
            .navigationTitle("Mahlzeiten")
            .navigationBarTitleDisplayMode(.inline)
            .vitaRootHeader { dayStrip }
            .toolbar { dayToolbar }
        case .history:
            AnalysisView(
                calorieGoal: userSettings.first?.calorieGoal ?? 1800,
                waterGoal: userSettings.first?.waterGoalML ?? 2500,
                zoomNamespace: historyZoom,
                onOpenMetric: { metric, range in
                    selectedHealthMetricDate = .now
                    navigation.show(.trend(metric, range: HealthTrendRange(range), fromHistory: true))
                }
            )
        case let .trend(metric, range, fromHistory):
            healthTrendView(for: metric, range: range)
                .navigationTransition(.zoom(sourceID: metric, in: fromHistory ? historyZoom : overviewZoom))
        }
    }

    /// Öffnet den Trend einer Karte auf Heute, bis zum gewählten Tag.
    private func openTrend(_ metric: HealthTrendMetric) {
        selectedHealthMetricDate = selectedDate
        navigation.show(.trend(metric, range: .week, fromHistory: false))
    }

    /// Wechselt von Heute in den Tab Aufgaben und zeigt dort diese Liste.
    private func openTasks(_ list: UUID?) {
        if let list { UserDefaults.standard.set(list.uuidString, forKey: ListSelection.tasksKey) }
        navigation.open(.tasks)
    }

    private var habitsTab: some TabContent<AppSection> {
        Tab(
            String(localized: AppSection.habits.title),
            systemImage: AppSection.habits.icon,
            value: AppSection.habits
        ) {
            NavigationStack {
                HabitsView()
                    .vitaPageBackground()
                    .vitaTabHeader(String(localized: AppSection.habits.title))
                    .toolbar { profileToolbar }
            }
            .vitaUndoToast()
        }
    }

    private var tasks: some TabContent<AppSection> {
        Tab(
            String(localized: AppSection.tasks.title),
            systemImage: AppSection.tasks.icon,
            value: AppSection.tasks
        ) {
            NavigationStack {
                TasksView()
                    .vitaTabHeader(String(localized: AppSection.tasks.title))
                    .toolbar { profileToolbar }
            }
            .vitaUndoToast()
        }
    }

    private var recipes: some TabContent<AppSection> {
        Tab(
            String(localized: AppSection.recipes.title),
            systemImage: AppSection.recipes.icon,
            value: AppSection.recipes
        ) {
            NavigationStack {
                RecipesView(onProfile: { showingSettings = true })
                    .vitaTabHeader(String(localized: AppSection.recipes.title))
            }
            .vitaUndoToast()
            // „Gegessen“ aus einem Rezept bucht auf den auf Heute gewählten Tag.
            .environment(\.bookingDay, selectedDate)
        }
    }

    private var shopping: some TabContent<AppSection> {
        Tab(
            String(localized: AppSection.shopping.title),
            systemImage: AppSection.shopping.icon,
            value: AppSection.shopping
        ) {
            NavigationStack {
                ShoppingView(hasDraft: $hasShoppingDraft, onProfile: { showingSettings = true })
                    .vitaTabHeader(String(localized: AppSection.shopping.title))
            }
            .vitaUndoToast()
        }
    }

    /// Tagesstreifen für Heute und die Mahlzeiten; beide teilen den Tag.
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
            announcement: "\(amount) Milliliter Wasser hinzugefügt"
        ) {
            WaterUndo.remove(entry, in: context)
        }
    }
}

// MARK: - PendingTarget

/// Ziel einer Mitteilung, das noch auf den Abgleich wartet.
private struct PendingTarget {
    let target: NotificationTarget
    /// Damit gewählte Liste; steht inzwischen eine andere da, gilt die.
    var selection: String
    /// So viele Abgleiche lang wird noch gesucht.
    var runs: Int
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
