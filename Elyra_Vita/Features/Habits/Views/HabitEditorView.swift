import SwiftData
import SwiftUI

/// Blatt zum Anlegen und Ändern einer Gewohnheit: Name, wie oft, Erinnerung,
/// dann Aussehen, Health-Automatik und Pause.
struct HabitEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.elyraAccentColor) private var accentColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let habit: Habit?
    /// Löscht nach der Rückfrage; das Blatt schließt sich dabei selbst.
    var onDelete: (() -> Void)?
    @State private var name: String
    @State private var note: String
    @State private var frequency: Frequency
    @State private var weeklyKind: WeeklyKind
    @State private var monthlyKind: MonthlyKind
    @State private var monthDay: Int
    @State private var weekdaysMask: Int
    /// Eigene Uhrzeit je Wochentag in Minuten (1 = Sonntag).
    @State private var weekdayTimes: [Int: Int]
    @State private var usesPerDayTimes: Bool
    @State private var targetCount: Int
    @State private var preset: HabitTimePreset
    @State private var reminderTime: Date
    @State private var symbolName: String
    @State private var colorName: String
    /// Zeigt auch die selteneren Symbole.
    @State private var showsAllSymbols: Bool
    @State private var deletion: Habit?
    /// Health-Automatik: an/aus, Kennzahl und Ziel.
    @State private var autoEnabled: Bool
    @State private var autoMetric: HabitAutoMetric
    @State private var autoTarget: Double
    /// Stand der Leseberechtigung für die gewählte Kennzahl; nil = wird geprüft.
    @State private var healthAccess: HabitHealthAccess?
    /// Heutiger Wert der gewählten Kennzahl, falls Apple Health einen liefert.
    @State private var healthValue: Double?
    /// Pause: die laufende oder nächste (siehe `Habit.currentOrUpcomingPause`).
    @State private var pauseEnabled: Bool
    @State private var pauseStart: Date
    @State private var pauseHasEnd: Bool
    @State private var pauseEnd: Date
    @State private var saveErrorMessage: String?
    @FocusState private var focusedField: Field?
    @ScaledMetric(relativeTo: .subheadline) private var weekdaySize: CGFloat = 40

    /// Gewähltes Symbol, sonst Vorschau nach der gewählten Tageszeit.
    private var symbol: String {
        if HabitSymbols.isAvailable(symbolName) { return symbolName }
        return HabitProgress.symbol(
            reminderHour: preset == .noReminder ? nil : Calendar.current.component(.hour, from: reminderTime)
        )
    }

    /// Ohne Wahl Grün wie bisher.
    private var selectedColor: HabitColor {
        HabitColor.resolved(colorName)
    }

    private enum Field { case name, note }

    /// Oberste Wahl im Editor; die Feinheiten stehen in `WeeklyKind` und `MonthlyKind`.
    private enum Frequency: String, CaseIterable, Identifiable {
        case daily, weekly, monthly
        var id: Self { self }
        var title: String {
            switch self {
            case .daily: "Täglich"
            case .weekly: "Wöchentlich"
            case .monthly: "Monatlich"
            }
        }
    }

    private enum WeeklyKind: String, CaseIterable, Identifiable {
        case days, count
        var id: Self { self }
        var title: String {
            switch self {
            case .days: "Bestimmte Tage"
            case .count: "Mehrmals"
            }
        }
    }

    private enum MonthlyKind: String, CaseIterable, Identifiable {
        case fixedDay, lastDay, count
        var id: Self { self }
        var title: String {
            switch self {
            case .fixedDay: "Fester Tag"
            case .lastDay: "Letzter Tag"
            case .count: "Mehrmals"
            }
        }
    }

    /// Wiederholung, wie sie gespeichert wird.
    private var recurrence: HabitRecurrence {
        switch frequency {
        case .daily: .daily
        case .weekly: weeklyKind == .days ? .selectedDays : .weekly
        case .monthly: monthlyKind == .count ? .monthly : .monthDay
        }
    }

    private var hasReminder: Bool {
        preset != .noReminder
    }

    private var defaultMinutes: Int {
        let components = Calendar.current.dateComponents([.hour, .minute], from: reminderTime)
        return (components.hour ?? 8) * 60 + (components.minute ?? 0)
    }

    private var selectedWeekdays: [Int] {
        Habit.weekdaysInWeekOrder().filter { weekdaysMask & (1 << ($0 - 1)) != 0 }
    }

    private func minutes(for weekday: Int) -> Int {
        usesPerDayTimes ? (weekdayTimes[weekday] ?? defaultMinutes) : defaultMinutes
    }

    /// Alle Eingaben, um Änderungen vor dem Schließen zu erkennen.
    private var inputs: [AnyHashable] {
        [name, note, frequency, weeklyKind, monthlyKind, monthDay, weekdaysMask, weekdayTimes, usesPerDayTimes,
         targetCount, preset, reminderTime, symbolName, colorName, autoEnabled, autoMetric, autoTarget,
         pauseEnabled, pauseStart, pauseHasEnd, pauseEnd]
    }

    init(habit: Habit? = nil, onDelete: (() -> Void)? = nil) {
        self.habit = habit
        self.onDelete = onDelete
        _name = State(initialValue: habit?.name ?? "")
        _note = State(initialValue: habit?.note ?? "")
        let recurrence = habit?.recurrence ?? .daily
        switch recurrence {
        case .daily: _frequency = State(initialValue: .daily)
        case .weekly, .selectedDays: _frequency = State(initialValue: .weekly)
        case .monthly, .monthDay: _frequency = State(initialValue: .monthly)
        }
        _weeklyKind = State(initialValue: recurrence == .weekly ? .count : .days)
        let storedMonthDay = habit?.monthDay ?? 0
        _monthlyKind = State(initialValue: recurrence == .monthly ? .count : (
            recurrence == .monthDay && storedMonthDay <= 0 ? .lastDay : .fixedDay
        ))
        _monthDay = State(initialValue: storedMonthDay > 0
            ? storedMonthDay
            : min(Calendar.current.component(.day, from: .now), 28))
        _weekdaysMask = State(initialValue: habit?.selectedWeekdaysMask ?? 0)
        _weekdayTimes = State(initialValue: habit?.weekdayTimes ?? [:])
        _usesPerDayTimes = State(initialValue: habit?.hasPerDayTimes ?? false)
        _targetCount = State(initialValue: habit?.targetCount ?? 1)
        _preset = State(initialValue: habit?.timePreset ?? .morning)
        _symbolName = State(initialValue: habit?.symbolName ?? "")
        _colorName = State(initialValue: habit?.colorName ?? "")
        // Ein gewähltes seltenes Symbol gleich zeigen.
        let symbolName = habit?.symbolName ?? ""
        _showsAllSymbols = State(
            initialValue: !symbolName.isEmpty && !HabitSymbols.common.contains { $0.name == symbolName }
        )
        let metric = habit?.autoMetric
        _autoEnabled = State(initialValue: habit?.hasHealthAutomation ?? false)
        _autoMetric = State(initialValue: metric ?? .steps)
        _autoTarget = State(initialValue: habit?.hasHealthAutomation == true
            ? (habit?.autoTarget ?? HabitAutoMetric.steps.defaultTarget)
            : (metric ?? .steps).defaultTarget)
        _reminderTime = State(
            initialValue: Calendar.current.date(
                from: habit?.reminderDateComponents ?? HabitTimePreset.morning.defaultComponents
            ) ?? .now
        )
        let pause = habit?.currentOrUpcomingPause()
        let today = Calendar.current.startOfDay(for: .now)
        _pauseEnabled = State(initialValue: pause != nil)
        _pauseStart = State(initialValue: pause?.start ?? today)
        _pauseHasEnd = State(initialValue: pause == nil || pause?.end != nil)
        _pauseEnd = State(initialValue: pause?.end
            ?? Calendar.current.date(byAdding: .day, value: 13, to: pause?.start ?? today)
            ?? today)
    }

    var body: some View {
        NavigationStack {
            formObservers(Form {
                Group {
                    Section {
                        HStack(spacing: VitaSpacing.medium) {
                            VitaSymbolField(systemImage: symbol, color: previewColor, size: 52)
                                .animation(.snappy, value: symbol)
                            TextField("Name", text: $name, prompt: Text("Zum Beispiel Lesen"))
                                .font(.title3.weight(.semibold))
                                .focused($focusedField, equals: .name)
                                .submitLabel(.next)
                                .onSubmit { focusedField = .note }
                        }
                        .padding(.vertical, VitaSpacing.xxSmall)
                        TextField("Notiz (optional)", text: $note, axis: .vertical)
                            .focused($focusedField, equals: .note)
                    }
                    repeatSection
                    reminderSection
                    Section("Farbe") { colorPicker }
                    Section("Symbol") { symbolPicker }
                    automationSection
                    if habit != nil {
                        pauseSection
                        VitaDeleteSection(title: "Gewohnheit löschen") { deletion = habit }
                    }
                }
                .listRowBackground(VitaPalette.card)
            })
            .scrollContentBackground(.hidden)
            .vitaDeleteConfirmation("Gewohnheit löschen?", item: $deletion, style: .alert) { habit in
                Text("\"\(habit.name)\" wird mit allen Haken dauerhaft entfernt.")
            } delete: { _ in
                onDelete?()
                dismiss()
            }
            .navigationTitle(habit == nil ? "Gewohnheit" : "Ändern")
            .navigationBarTitleDisplayMode(.inline)
            // Neu: gleich tippen können, wie bei den Listen. Erst wenn das Blatt
            // steht, sonst greift der Fokus nicht.
            .task {
                guard habit == nil, name.isEmpty else { return }
                try? await Task.sleep(for: .milliseconds(450))
                focusedField = .name
            }
            .vitaGuardsUnsavedChanges(tracking: inputs) { dismiss() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(habit == nil ? "Anlegen" : "Speichern", action: save)
                        .disabled(
                            name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || validationMessage != nil
                                || automationValidationMessage != nil
                        )
                }
            }
            .onChange(of: preset) { _, newValue in
                if newValue != .custom, newValue != .noReminder {
                    reminderTime = Calendar.current.date(from: newValue.defaultComponents) ?? reminderTime
                }
            }
            .vitaMessageAlert("Speichern fehlgeschlagen", message: $saveErrorMessage, fallback: "Die Gewohnheit konnte nicht gespeichert werden.")
        }
    }

    // MARK: Symbol und Farbe

    /// Dieselbe Farbe wie auf der Seite: Ohne Wahl das Grün der Gewohnheiten.
    private var previewColor: Color {
        colorName.isEmpty ? VitaPalette.habits : selectedColor.color
    }

    /// Zwei volle Reihen Farben; bei sehr großer Schrift weniger
    /// Spalten, damit jede Fläche 44 Punkte breit bleibt.
    private func gridColumns(_ count: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: VitaSpacing.xxSmall), count: count)
    }

    private var isLargeText: Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    @ViewBuilder
    private var symbolPicker: some View {
        LazyVGrid(columns: gridColumns(isLargeText ? 4 : 6), spacing: 10) {
            ForEach(showsAllSymbols ? HabitSymbols.all : HabitSymbols.common, id: \.name) { item in
                let selected = symbolName == item.name
                Button { symbolName = item.name } label: {
                    VitaSymbolField(systemImage: item.name, color: previewColor)
                        .overlay {
                            if selected {
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .strokeBorder(previewColor.vitaReadable, lineWidth: 2.5)
                                    .padding(-3)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        // Symbole wachsen nur mäßig mit, sonst passen keine Spalten mehr.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.vertical, VitaSpacing.xSmall)
        .sensoryFeedback(.selection, trigger: symbolName)
        if !showsAllSymbols {
            Button("Mehr Symbole") { withAnimation(.snappy) { showsAllSymbols = true } }
                .accessibilityIdentifier("habit.symbols.more")
        }
        if !symbolName.isEmpty {
            Button("Symbol nach Tageszeit") { symbolName = "" }
        }
    }

    private var colorPicker: some View {
        LazyVGrid(columns: gridColumns(isLargeText ? 4 : 8), spacing: VitaSpacing.xxSmall) {
            ForEach(HabitColor.allCases) { item in
                let selected = selectedColor == item
                Button { colorName = item.rawValue } label: {
                    Circle()
                        .fill(item.color.vitaSymbolFill)
                        .frame(width: 30, height: 30)
                        .overlay {
                            if selected {
                                Image(systemName: "checkmark")
                                    .font(.caption.bold())
                                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .sensoryFeedback(.selection, trigger: selected)
            }
        }
        .padding(.vertical, VitaSpacing.xxSmall)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Farbe")
    }

    // MARK: Wiederholung

    private var repeatSection: some View {
        Section {
            kindPicker("Häufigkeit", selection: $frequency.animation(.snappy), cases: Frequency.allCases) { $0.title }
            switch frequency {
            case .daily:
                EmptyView()
            case .weekly:
                kindPicker("Art", selection: $weeklyKind.animation(.snappy), cases: WeeklyKind.allCases) { $0.title }
                if weeklyKind == .days {
                    weekdayPicker
                } else {
                    Stepper("\(min(targetCount, 7))-mal pro Woche", value: weeklyCount, in: 1 ... 7)
                }
            case .monthly:
                kindPicker("Art", selection: $monthlyKind.animation(.snappy), cases: MonthlyKind.allCases) { $0.title }
                switch monthlyKind {
                case .fixedDay:
                    Stepper("Am \(monthDay). des Monats", value: $monthDay, in: 1 ... 31)
                case .lastDay:
                    EmptyView()
                case .count:
                    Stepper("\(targetCount)-mal pro Monat", value: $targetCount, in: 1 ... 31)
                }
            }
            if let validationMessage {
                Label(validationMessage, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Wie oft?")
        } footer: {
            Text(repeatFooter)
        }
    }

    /// Segmente; bei sehr großer Schrift ein Menü, damit nichts abgeschnitten wird.
    @ViewBuilder
    private func kindPicker<Value: Hashable>(
        _ title: String,
        selection: Binding<Value>,
        cases: [Value],
        label: @escaping (Value) -> String
    ) -> some View {
        let picker = Picker(title, selection: selection) {
            ForEach(cases, id: \.self) { Text(label($0)).tag($0) }
        }
        if isLargeText {
            picker.pickerStyle(.menu)
        } else {
            picker.pickerStyle(.segmented).listRowSeparator(.hidden)
        }
    }

    private var weeklyCount: Binding<Int> {
        Binding(get: { min(targetCount, 7) }, set: { targetCount = $0 })
    }

    /// Kurzer Hinweis, warum noch nicht gespeichert werden kann.
    private var validationMessage: String? {
        if recurrence == .selectedDays, weekdaysMask == 0 {
            return "Wähle mindestens einen Tag."
        }
        return nil
    }

    /// Erklärt die Wahl in einem Satz.
    private var repeatFooter: String {
        switch recurrence {
        case .daily: return "Jeden Tag."
        case .selectedDays: return "Nur an den markierten Tagen."
        case .weekly: return "An beliebigen Tagen, bis das Wochenziel erreicht ist."
        case .monthly: return "An beliebigen Tagen, bis das Monatsziel erreicht ist."
        case .monthDay:
            if monthlyKind == .lastDay { return "Am letzten Tag jedes Monats, auch im Februar." }
            return monthDay > 28 ? "In kürzeren Monaten am letzten Tag." : "Jeden Monat am \(monthDay)."
        }
    }

    // MARK: Erinnerung

    private var reminderSection: some View {
        Section {
            Picker("Zeitpunkt", selection: $preset) {
                ForEach(HabitTimePreset.allCases) { Text($0.title).tag($0) }
            }
            let timeTitle = usesPerDayTimes && recurrence == .selectedDays ? "Standard-Uhrzeit" : "Uhrzeit"
            if preset == .noReminder {
                EmptyView()
            } else if preset == .custom {
                DatePicker(timeTitle, selection: $reminderTime, displayedComponents: .hourAndMinute)
            } else {
                LabeledContent(timeTitle, value: reminderTime.formatted(date: .omitted, time: .shortened))
            }
            if hasReminder, recurrence == .selectedDays {
                Toggle("Eigene Uhrzeit je Tag", isOn: $usesPerDayTimes.animation(.snappy))
                if usesPerDayTimes {
                    let names = Calendar.current.standaloneWeekdaySymbols
                    ForEach(selectedWeekdays, id: \.self) { weekday in
                        DatePicker(names[weekday - 1], selection: dayTime(weekday), displayedComponents: .hourAndMinute)
                            .padding(.leading, VitaSpacing.small)
                    }
                }
            }
        } header: {
            Text("Erinnerung")
        } footer: {
            Text(reminderPreview)
        }
    }

    private func dayTime(_ weekday: Int) -> Binding<Date> {
        Binding(
            get: {
                let value = minutes(for: weekday)
                return Calendar.current.date(bySettingHour: value / 60, minute: value % 60, second: 0, of: .now) ?? .now
            },
            set: { date in
                let components = Calendar.current.dateComponents([.hour, .minute], from: date)
                weekdayTimes[weekday] = (components.hour ?? 0) * 60 + (components.minute ?? 0)
            }
        )
    }

    /// Vorschau-Satz, z. B. „Du wirst erinnert: Mo–Do 15:00 · Fr 13:00“.
    private var reminderPreview: String {
        let time = Habit.timeText(minutes: defaultMinutes)
        switch recurrence {
        case .selectedDays:
            guard !selectedWeekdays.isEmpty else { return "Wähle mindestens einen Tag." }
            let text = Habit.weekdayScheduleText(
                weekdays: selectedWeekdays,
                minutes: minutes(for:),
                showsTime: hasReminder
            )
            return hasReminder ? "Du wirst erinnert: \(text)." : "\(text), ohne Erinnerung."
        case _ where !hasReminder:
            return "Ohne Erinnerung."
        case .daily:
            return "Du wirst täglich um \(time) erinnert."
        case .monthDay:
            let day = monthlyKind == .lastDay ? "am letzten Tag des Monats" : "am \(monthDay). des Monats"
            return "Du wirst \(day) um \(time) erinnert."
        case .weekly, .monthly:
            return "Du wirst um \(time) erinnert, verteilt über den Zeitraum, solange das Ziel offen ist."
        }
    }

    // MARK: Automatisch abhaken

    private var automationValidationMessage: String? {
        autoEnabled ? autoMetric.validationMessage(for: autoTarget) : nil
    }

    private var automationSection: some View {
        Section {
            Toggle(isOn: $autoEnabled.animation(.snappy)) {
                Label {
                    Text("Mit Apple Health abhaken")
                } icon: {
                    Image(systemName: "heart.fill").foregroundStyle(VitaPalette.health.vitaReadable)
                }
            }
            .accessibilityIdentifier("habit.auto.toggle")
            if autoEnabled {
                Picker("Wert", selection: $autoMetric) {
                    ForEach(HabitAutoMetric.allCases) { metric in
                        Label(metric.title, systemImage: metric.symbol).tag(metric)
                    }
                }
                Stepper(value: $autoTarget, in: autoMetric.range, step: autoMetric.step) {
                    // Bei sehr großer Schrift untereinander, sonst trennt die Einheit mitten im Wort.
                    if isLargeText {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Ziel")
                            Text(autoMetric.targetText(autoTarget)).foregroundStyle(.secondary)
                        }
                    } else {
                        LabeledContent("Ziel", value: autoMetric.targetText(autoTarget))
                    }
                }
                .accessibilityValue(autoMetric.targetText(autoTarget))
                healthStatus
                if let automationValidationMessage {
                    Label(automationValidationMessage, systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        } header: {
            Text("Automatisch abhaken")
        } footer: {
            Text(autoEnabled
                ? "Nutzt Apple Health. Beim Öffnen der App setzt sich der Haken, sobald das Ziel erreicht ist. Nimmst du ihn zurück, bleibt er für heute offen."
                : "Optional: Schritte, aktive Energie, Trainingsminuten oder Schlaf haken die Gewohnheit selbst ab.")
        }
    }

    /// Hängt am Formular, nicht an der `Section`: dort liefe jeder Modifier
    /// einmal je Zeile (mehrfache Health-Abfragen). Für Automatik und Pause.
    private func formObservers(_ content: some View) -> some View {
        content
            .onChange(of: autoEnabled) { _, isOn in
                if isOn { Task { await requestAccessIfNeeded() } }
            }
            .onChange(of: autoMetric) { _, newValue in
                autoTarget = newValue.defaultTarget
                Task { await requestAccessIfNeeded() }
            }
            .task(id: autoEnabled ? autoMetric.rawValue : "") {
                guard autoEnabled else { return }
                healthValue = nil
                healthAccess = await HabitAutoCheckService.shared.access(for: autoMetric)
                if healthAccess == .requested {
                    healthValue = await HabitAutoCheckService.shared.todayValue(for: autoMetric)
                }
            }
            .onChange(of: pauseStart) { _, newValue in
                if pauseEnd < newValue { pauseEnd = newValue }
            }
    }

    /// Verbindungsstand ehrlich: nicht verfügbar, noch nicht erlaubt oder Wert von heute.
    @ViewBuilder
    private var healthStatus: some View {
        switch healthAccess {
        case .none:
            EmptyView()
        case .unavailable:
            Label(
                "Apple Health ist hier nicht verbunden. Die Gewohnheit wird nicht automatisch abgehakt.",
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.footnote)
            .foregroundStyle(.orange)
        case .notRequested:
            Button("Zugriff auf \(autoMetric.title) erlauben", systemImage: "heart.text.square") {
                Task { await requestAccessIfNeeded() }
            }
        case .requested:
            if let value = healthValue {
                LabeledContent("Heute", value: autoMetric.progressText(value: value, target: autoTarget))
                    .font(.footnote)
            } else {
                Text("Noch keine Daten von heute. Kommt nichts an, erlaube das Lesen in der Health-App unter „Teilen“ › „Apps“ › „Elyra Vita“.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Fragt nur, wenn der Nutzer die Automatik einschaltet oder die Kennzahl wechselt.
    private func requestAccessIfNeeded() async {
        guard autoEnabled else { return }
        let metric = autoMetric
        var access = await HabitAutoCheckService.shared.access(for: metric)
        if access == .notRequested {
            try? await HabitAutoCheckService.shared.requestReadAccess(for: metric)
            access = await HabitAutoCheckService.shared.access(for: metric)
        }
        guard metric == autoMetric else { return }
        healthAccess = access
        healthValue = access == .requested ? await HabitAutoCheckService.shared.todayValue(for: metric) : nil
    }

    // MARK: Pause

    /// Bis 14 Tage zurück; eine schon länger laufende Pause behält ihren Beginn.
    private var earliestPauseStart: Date {
        let earliest = Habit.earliestPauseStart()
        guard let running = habit?.currentOrUpcomingPause() else { return earliest }
        return min(running.start, earliest)
    }

    /// Ob die Gewohnheit heute pausiert ist (gespeicherter Stand).
    private var isPausedToday: Bool {
        habit?.isPaused(on: .now) ?? false
    }

    private var pauseSection: some View {
        Section {
            Toggle(isOn: $pauseEnabled.animation(.snappy)) {
                Label("Pausieren", systemImage: "pause.circle.fill")
            }
            .accessibilityIdentifier("habit.pause.toggle")
            if pauseEnabled {
                HabitPauseFields(start: $pauseStart, hasEnd: $pauseHasEnd, end: $pauseEnd, earliestStart: earliestPauseStart)
            }
            if isPausedToday {
                Button("Pause beenden", systemImage: "play.circle") {
                    pauseEnabled = false
                    save()
                }
                .accessibilityIdentifier("habit.pause.end.button")
            }
        } header: {
            Text("Pause")
        } footer: {
            Text(pauseFooter)
        }
    }

    private var pauseFooter: String {
        guard pauseEnabled else {
            return "Für Urlaub oder Krankheit: Deine Serie bleibt erhalten, solange die Gewohnheit pausiert ist."
        }
        let goal = recurrence == .weekly || recurrence == .monthly
            ? " Wochen- und Monatsziele werden in teilweise pausierten Zeiträumen anteilig kleiner."
            : ""
        let open = pauseHasEnd ? "" : " Ohne Enddatum läuft die Pause, bis du sie beendest."
        return HabitPauseFields.explanation + goal + open
    }

    /// Die Pause, wie sie gespeichert wird; nil ohne Pause.
    private var editedPause: HabitPause? {
        pauseEnabled ? HabitPauseFields.pause(start: pauseStart, hasEnd: pauseHasEnd, end: pauseEnd) : nil
    }

    // MARK: Wochentage

    private var weekdayPicker: some View {
        let symbols = Calendar.current.shortStandaloneWeekdaySymbols
        let names = Calendar.current.standaloneWeekdaySymbols
        // In einer Reihe höchstens 44 Punkte, damit sieben Kreise auch bei großer Schrift passen.
        let side = min(weekdaySize, isLargeText ? 56 : 44)
        let chips = ForEach(Habit.weekdaysInWeekOrder(), id: \.self) { weekday in
            let selected = weekdaysMask & (1 << (weekday - 1)) != 0
            Button { weekdaysMask ^= 1 << (weekday - 1) } label: {
                Text(symbols[weekday - 1])
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(width: side, height: side)
                    .foregroundStyle(selected ? accentColor.vitaOnColor : .primary)
                    .background(selected ? accentColor : Color.secondary.opacity(0.12), in: Circle())
                    .frame(maxWidth: isLargeText ? nil : .infinity, minHeight: 44)
                    .frame(minWidth: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(names[weekday - 1])
            .accessibilityAddTraits(selected ? .isSelected : [])
            .sensoryFeedback(.selection, trigger: selected)
        }
        // Eine Reihe wie im Prototyp; bei sehr großer Schrift zwei Reihen statt
        // abgeschnittener Kreise.
        return Group {
            if isLargeText {
                VitaFlowLayout(spacing: VitaSpacing.xSmall) { chips }
            } else {
                HStack(spacing: 0) { chips }
            }
        }
        .padding(.vertical, VitaSpacing.xxSmall)
    }

    private func save() {
        let components = Calendar.current.dateComponents([.hour, .minute], from: reminderTime)
        let hour = components.hour ?? 8
        let minute = components.minute ?? 0
        let configuration = HabitUpdateConfiguration(
            name: name,
            note: note,
            recurrence: recurrence,
            weekdaysMask: recurrence == .selectedDays ? weekdaysMask : (habit?.selectedWeekdaysMask ?? 0),
            anchorDate: habit?.anchorDate ?? .now,
            targetCount: targetCount,
            preset: preset,
            hour: hour,
            minute: minute,
            symbolName: symbolName,
            colorName: colorName,
            weekdayTimes: usesPerDayTimes && hasReminder ? weekdayTimes : [:],
            monthDay: monthlyKind == .lastDay ? 0 : monthDay,
            autoMetric: autoEnabled ? autoMetric : nil,
            autoTarget: autoTarget
        )
        if let habit {
            habit.update(with: configuration)
            // Nur bei einer Änderung schreiben, damit unberührte Pausen bleiben, wie sie sind.
            if editedPause != habit.currentOrUpcomingPause() {
                habit.setPause(editedPause)
            }
        } else {
            let newHabit = Habit(name: name, recurrence: recurrence, anchorDate: .now)
            newHabit.update(with: configuration)
            modelContext.insert(newHabit)
        }
        if PersistenceErrorReporter.save(modelContext, operation: "Habit speichern", onError: { saveErrorMessage = $0 }) {
            dismiss()
        }
    }
}
