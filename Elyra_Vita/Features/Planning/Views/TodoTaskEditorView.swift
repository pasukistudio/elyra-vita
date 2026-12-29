import SwiftData
import SwiftUI

struct TodoTaskEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    private let list: TodoList
    private let task: TodoTask?
    @State private var title: String
    @State private var note: String
    @State private var hasDueDate: Bool
    @State private var dueDate: Date
    @State private var priority: Int
    // Haushaltspunkte, nur in Listen, die Punkte zählen.
    @State private var recurrence: TodoRecurrence
    /// Gewählte Wochentage als Bitmaske (siehe `WeekdayMask`), mindestens einer.
    @State private var weekdays: Int
    @State private var intervalDays: Int
    /// Anzahl bei „x-mal pro Woche/Monat“.
    @State private var times: Int
    @State private var points: Int
    @State private var hasReminder: Bool
    @State private var reminderTime: Date
    /// Gespeicherter Name; leer oder hier unbekannt heißt automatisch. Ein
    /// unbekannter bleibt stehen, bis jemand etwas wählt.
    @State private var symbolName: String
    @State private var colorName: String
    @State private var askToDelete = false
    @FocusState private var titleFocused: Bool
    @Environment(\.elyraAccentColor) private var accentColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var weekdaySize: CGFloat = 40
    /// Kennt der Server mehrere Wochentage? Vorher gibt es wie bisher nur einen.
    private let offersSeveralWeekdays: Bool
    /// Kennt der Server „x-mal pro Woche/Monat“? Vorher gibt es die Art nicht.
    private let offersTimes: Bool
    /// Kennt der Server „bei Bedarf“? Vorher gibt es die Art nicht.
    private let offersOnDemand: Bool
    /// Kennt der Server einmalige Aufgaben mit Punkten? Vorher ist „Einmalig“
    /// wie bisher eine Aufgabe ohne Punkte.
    private let offersOnce: Bool

    /// Die Arten im Auswahlfeld; „Anzahl“ steht für pro Woche und pro Monat.
    private enum Kind: Hashable {
        case none, once, weekly, interval, count, onDemand

        var systemImage: String {
            switch self {
            case .none: "circle"
            case .once: "1.circle"
            case .weekly: "calendar"
            case .interval: "arrow.trianglehead.2.clockwise"
            case .count: "number"
            case .onDemand: "hand.tap"
            }
        }
    }

    /// Mit „einmalig mit Punkten“ heißt die gewöhnliche Aufgabe „Ohne Punkte“.
    private func title(of kind: Kind) -> String {
        switch kind {
        case .none: hasOnce ? "Ohne Punkte" : TodoRecurrence.none.title
        case .once: TodoRecurrence.once.title
        case .weekly: TodoRecurrence.weekly.title
        case .interval: TodoRecurrence.interval.title
        case .count: "Anzahl pro Woche/Monat"
        case .onDemand: TodoRecurrence.onDemand.title
        }
    }

    /// „Einmalig“ ist hier die Art mit Punkten.
    private var hasOnce: Bool {
        offersOnce || recurrence == .once || task?.recurrence == .once
    }

    private var kinds: [Kind] {
        // Eine Aufgabe, die eine Art schon hat, behält die Wahl immer. Ohne
        // Punkte gibt es in einer Punkte-Liste nur noch für Aufgaben, die schon so sind.
        var kinds: [Kind] = hasOnce ? [.once] : [.none]
        kinds += [.weekly, .interval]
        if offersTimes || recurrence.isCount { kinds.append(.count) }
        if offersOnDemand || recurrence == .onDemand { kinds.append(.onDemand) }
        if hasOnce, task?.recurrence == TodoRecurrence.none { kinds.append(.none) }
        return kinds
    }

    private var kind: Binding<Kind> {
        Binding(
            get: {
                switch recurrence {
                case .none: .none
                case .once: .once
                case .weekly: .weekly
                case .interval: .interval
                case .perWeek, .perMonth: .count
                case .onDemand: .onDemand
                }
            },
            set: { newKind in
                switch newKind {
                case .none: recurrence = .none
                case .once: recurrence = .once
                case .weekly: recurrence = .weekly
                case .interval: recurrence = .interval
                case .count: if !recurrence.isCount { recurrence = .perWeek }
                case .onDemand: recurrence = .onDemand
                }
                times = min(times, recurrence.maxTimes)
            }
        )
    }

    /// Schnellwahl für die Fälligkeit; „Datum“ öffnet den Kalender.
    private enum DueChoice: String, CaseIterable, Identifiable {
        case none, today, tomorrow, nextWeek, date
        var id: String { rawValue }
        var title: String {
            switch self {
            case .none: "Ohne"
            case .today: "Heute"
            case .tomorrow: "Morgen"
            case .nextWeek: "Nächste Woche"
            case .date: "Datum"
            }
        }
    }

    private var selectedChoice: DueChoice {
        guard hasDueDate else { return .none }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let day = calendar.startOfDay(for: dueDate)
        switch calendar.dateComponents([.day], from: today, to: day).day ?? 0 {
        case 0: return .today
        case 1: return .tomorrow
        case 7: return .nextWeek
        default: return .date
        }
    }

    private func apply(_ choice: DueChoice) {
        let today = Calendar.current.startOfDay(for: .now)
        func day(_ offset: Int) -> Date {
            Calendar.current.date(byAdding: .day, value: offset, to: today) ?? today
        }
        switch choice {
        case .none: hasDueDate = false
        case .today: hasDueDate = true; dueDate = today
        case .tomorrow: hasDueDate = true; dueDate = day(1)
        case .nextWeek: hasDueDate = true; dueDate = day(7)
        case .date:
            if !hasDueDate { dueDate = day(2) }
            hasDueDate = true
        }
    }

    /// Nach dem erfolgreichen Speichern, bevor das Blatt schließt.
    private let onSaved: () -> Void

    /// `initialTitle`: schon eingetippt (Punkte-Liste, Eingabe mit Return).
    init(
        list: TodoList, task: TodoTask? = nil, initialTitle: String = "", offersSeveralWeekdays: Bool? = nil,
        offersTimes: Bool? = nil, offersOnDemand: Bool? = nil, offersOnce: Bool? = nil,
        onSaved: @escaping () -> Void = {}
    ) {
        self.list = list
        self.onSaved = onSaved
        self.task = task
        self.offersSeveralWeekdays = offersSeveralWeekdays ?? SyncCoordinator.shared.multipleWeekdaysAvailable
        self.offersTimes = offersTimes ?? SyncCoordinator.shared.timesPerPeriodAvailable
        self.offersOnDemand = offersOnDemand ?? SyncCoordinator.shared.onDemandAvailable
        self.offersOnce = offersOnce ?? SyncCoordinator.shared.onceAvailable
        _title = State(initialValue: task?.title ?? initialTitle)
        _note = State(initialValue: task?.note ?? "")
        _hasDueDate = State(initialValue: task?.dueDate != nil)
        _dueDate = State(initialValue: task?.dueDate ?? .now)
        _priority = State(initialValue: task?.priority ?? 1)
        let today = PlainDay.string(from: .now)
        _recurrence = State(initialValue: task?.recurrence ?? (list.countsPoints ? .weekly : .none))
        let ownDays = task?.weekdays ?? 0
        _weekdays = State(initialValue: ownDays != 0 ? ownDays : WeekdayMask.bit(PlainDay.isoWeekday(of: today) ?? 6))
        _intervalDays = State(initialValue: task?.recurrence == .interval ? task?.intervalDays ?? 2 : 2)
        _times = State(initialValue: (task?.recurrence.isCount ?? false) ? task?.times ?? 2 : 2)
        _points = State(initialValue: task?.points ?? 1)
        _symbolName = State(initialValue: task?.symbolName ?? "")
        _colorName = State(initialValue: task?.colorName ?? "")
        _hasReminder = State(initialValue: task?.reminderMinutes != nil)
        let minutes = task?.reminderMinutes ?? 9 * 60
        _reminderTime = State(initialValue: Calendar.current.date(
            bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now
        ) ?? .now)
    }

    /// Wiederholung und Punkte gibt es nur in Listen, die Punkte zählen.
    private var offersPoints: Bool {
        list.countsPoints
    }

    /// Wiederkehrend oder einmalig mit Punkten.
    private var hasPlan: Bool {
        offersPoints && recurrence != .none
    }

    /// Einmalig mit Punkten: Datum wie bei gewöhnlichen Aufgaben, dazu Punkte.
    private var isOnce: Bool {
        offersPoints && recurrence == .once
    }

    /// Erinnern geht bei wiederkehrenden (außer „bei Bedarf“) und bei
    /// einmaligen mit Datum.
    private var offersReminder: Bool {
        hasPlan && recurrence != .onDemand && (!isOnce || hasDueDate)
    }

    private var reminderMinutes: Int? {
        guard hasReminder else { return nil }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: reminderTime)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// Wann die Aufgabe als Nächstes fällig ist, nach dem Speichern.
    private var dueHint: String? {
        guard hasPlan, !isOnce, !recurrence.isCount, recurrence != .onDemand else { return nil }
        let today = PlainDay.string(from: .now)
        let unchanged = task.map { task in
            task.recurrence == recurrence && task.nextDue != nil
                && (recurrence != .weekly || task.weekdays == weekdays)
                && (recurrence != .interval || task.intervalDays == intervalDays)
        } ?? false
        let due = unchanged ? task?.nextDue
            : TodoRecurrenceRules.firstDue(recurrence: recurrence, weekdays: weekdays, today: today)
        guard let due, let date = PlainDay.date(from: due) else { return nil }
        let text = ChoreFormat.day(date)
        let sentence = text.hasSuffix(".") ? text : text + "."
        return unchanged ? "Als Nächstes fällig: \(sentence)" : "Zuerst fällig: \(sentence)"
    }

    /// Alle Eingaben, um Änderungen vor dem Schließen zu erkennen.
    private var inputs: [AnyHashable] {
        [title, note, hasDueDate, dueDate, priority, recurrence, weekdays, intervalDays, times, points,
         hasReminder, reminderTime, symbolName, colorName]
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        HStack(spacing: VitaSpacing.medium) {
                            VitaSymbolField(systemImage: symbol, color: symbolColor, tone: .tasks, size: 52)
                                .animation(.snappy, value: symbol)
                            TextField("Was ist zu tun?", text: $title)
                                .font(.title3.weight(.semibold))
                                .focused($titleFocused)
                        }
                        .padding(.vertical, VitaSpacing.xxSmall)
                        TextField("Notiz (optional)", text: $note, axis: .vertical)
                            .lineLimit(2 ... 5)
                    } footer: {
                        Text("In „\(list.name)“")
                    }

                    if offersPoints {
                        recurrenceSection
                    }

                    if hasPlan {
                        pointsSection
                    }

                    // Einmalig mit Punkten hat ein Datum wie gewöhnliche Aufgaben.
                    if !hasPlan || isOnce {
                        Section("Fällig") {
                            VitaFlowLayout {
                                ForEach(DueChoice.allCases) { choice in
                                    Button {
                                        withAnimation(.snappy) { apply(choice) }
                                    } label: {
                                        VitaChip(title: choice.title, isSelected: selectedChoice == choice, tint: accentColor)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityAddTraits(selectedChoice == choice ? .isSelected : [])
                                }
                            }
                            .padding(.vertical, VitaSpacing.xxSmall)
                            if hasDueDate {
                                DatePicker("Datum", selection: $dueDate, displayedComponents: .date)
                            }
                        }
                    }

                    // Bei Bedarf ist nie etwas fällig, einmalig nur mit Datum: sonst
                    // gibt es nichts zu erinnern.
                    if offersReminder {
                        reminderSection
                    }

                    // Aufgaben mit Punkten ordnen sich nach Fälligkeit, nicht nach Priorität.
                    if !hasPlan {
                        Section("Priorität") {
                            Picker("Priorität", selection: $priority) {
                                Text("Niedrig").tag(0)
                                Text("Normal").tag(1)
                                Text("Hoch").tag(2)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }
                    }

                    Section("Farbe") {
                        VitaAutomaticRow(detail: "Farbe der Aufgaben", isSelected: symbolColor == nil) {
                            colorName = ""
                        } icon: {
                            VitaColorDot(color: VitaTone.tasks.solid)
                        }
                        .accessibilityIdentifier("task.color.automatic")
                        VitaColorPicker(selected: HabitColor(rawValue: colorName)) { colorName = $0.rawValue }
                    }
                    Section("Symbol") {
                        VitaAutomaticRow(
                            detail: "Passend zum Namen", isSelected: !HabitSymbols.isAvailable(symbolName)
                        ) {
                            symbolName = ""
                        } icon: {
                            VitaSymbolField(systemImage: TaskSymbol.name(for: title), color: symbolColor, tone: .tasks)
                                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        }
                        .accessibilityIdentifier("task.symbol.automatic")
                        VitaSymbolPicker(
                            selection: $symbolName, common: TaskAppearance.commonSymbols, all: TaskAppearance.allSymbols,
                            color: symbolColor, tone: .tasks, moreIdentifier: "task.symbols.more"
                        )
                    }

                    if task != nil {
                        VitaDeleteSection(title: "Aufgabe löschen") { askToDelete = true }
                    }
                }
                .listRowBackground(VitaPalette.card)
            }
            .vitaForm()
            .vitaDeleteConfirmation("Aufgabe löschen?", item: deletion, style: .alert) { task in
                Text("\"\(task.title)\" wird dauerhaft aus dieser Liste entfernt.")
            } delete: { task in
                modelContext.delete(task)
                PersistenceErrorReporter.save(modelContext, operation: "To-do löschen")
                dismiss()
            }
            .navigationTitle(task == nil ? "Neue Aufgabe" : "Aufgabe")
            .navigationBarTitleDisplayMode(.inline)
            // Mit schon eingetipptem Titel geht es um Plan und Punkte: keine Tastatur.
            .task { if task == nil, title.isEmpty { titleFocused = true } }
            .vitaGuardsUnsavedChanges(tracking: inputs) { dismiss() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(task == nil ? "Anlegen" : "Speichern") { save() }
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    // MARK: - Symbol und Farbe

    private var symbol: String {
        TaskAppearance.symbol(symbolName, title: title)
    }

    private var symbolColor: Color? {
        TaskAppearance.color(colorName)
    }

    // MARK: - Haushaltspunkte

    private var recurrenceSection: some View {
        Section {
            // Ein Menü statt Segmenten: Fünf Arten passen auf schmalen iPhones
            // nicht lesbar nebeneinander.
            Picker(selection: kind.animation(.snappy)) {
                ForEach(kinds, id: \.self) { option in
                    Label(title(of: option), systemImage: option.systemImage).tag(option)
                }
            } label: {
                Text("Art")
            }
            .pickerStyle(.menu)

            switch recurrence {
            case .weekly:
                if offersSeveralWeekdays {
                    weekdayChooser
                } else {
                    Picker("Wochentag", selection: singleWeekday.animation(.snappy)) {
                        ForEach(1 ... 7, id: \.self) { day in
                            Text(ChoreFormat.weekdayShort[day - 1])
                                .accessibilityLabel(ChoreFormat.schedule(recurrence: .weekly, weekday: day, intervalDays: 1))
                                .tag(day)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            case .interval:
                Stepper(value: $intervalDays, in: 1 ... 365) {
                    Text(ChoreFormat.schedule(recurrence: .interval, weekday: nil, intervalDays: intervalDays))
                        .monospacedDigit()
                }
            case .perWeek, .perMonth:
                countChooser
            case .none, .onDemand, .once:
                EmptyView()
            }
        } header: {
            Text("Wiederholung")
        } footer: {
            switch recurrence {
            case .none:
                Text(hasOnce ? "Eine gewöhnliche Aufgabe ohne Punkte." : "Einmalige Aufgaben bringen keine Punkte.")
            case .once:
                Text("Für alles, was nur einmal anfällt, etwa einen Schreibtisch aufbauen. Wer zuerst abhakt, bekommt die Punkte; danach ist die Aufgabe erledigt. Mit Datum ist sie ab dem Tag dran und danach überfällig, ohne Datum nie.")
            case .weekly: Text(weeklyFooter)
            case .interval: Text(["Gezählt ab dem letzten Erledigen.", dueHint].compactMap(\.self).joined(separator: " "))
            case .perWeek, .perMonth: Text(countFooter)
            case .onDemand:
                Text("Für alles, was anfällt, wenn es anfällt, etwa Waschmaschine oder Spülmaschine. Nie fällig, keine Erinnerung. Jeder Haken bringt die Punkte, auch mehrmals direkt nacheinander. Ein Versehen nimmst du unter „Erledigt“ zurück.")
            }
        }
    }

    /// Woche oder Monat und wie oft darin.
    @ViewBuilder
    private var countChooser: some View {
        Picker("Zeitraum", selection: $recurrence.animation(.snappy)) {
            Text("Pro Woche").tag(TodoRecurrence.perWeek)
            Text("Pro Monat").tag(TodoRecurrence.perMonth)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .onChange(of: recurrence) { times = min(times, recurrence.maxTimes) }
        Stepper(value: $times, in: 1 ... recurrence.maxTimes) {
            Text(ChoreFormat.schedule(recurrence: recurrence, weekdays: 0, intervalDays: 1, times: times))
                .monospacedDigit()
        }
        .accessibilityValue(ChoreFormat.schedule(recurrence: recurrence, weekdays: 0, intervalDays: 1, times: times, wide: true))
    }

    private var countFooter: String {
        let end = recurrence == .perMonth ? "bis zum Monatsende" : "bis Sonntag"
        let text = "An beliebigen Tagen, höchstens einmal am Tag. Jeder Haken bringt die Punkte. "
            + "Was \(end) nicht geschafft ist, verfällt ohne Minuspunkte."
        // Bei einer Änderung zählt, was im Zeitraum schon abgehakt ist.
        guard let task, task.recurrence.isCount, task.recurrence != recurrence || task.times != times else { return text }
        return text + " Haken, die \(recurrence.currentPeriod) schon gemacht sind, zählen mit."
    }

    /// Ein Tag wie bisher (Server ohne mehrere Wochentage): der erste gewählte.
    private var singleWeekday: Binding<Int> {
        Binding(
            get: { WeekdayMask.first(weekdays) ?? 1 },
            set: { weekdays = WeekdayMask.bit($0) }
        )
    }

    private var weeklyFooter: String {
        guard offersSeveralWeekdays else {
            return ["Jede Woche am selben Tag.", dueHint].compactMap(\.self).joined(separator: " ")
        }
        let text = WeekdayMask.days(weekdays).count == 1
            ? "Jede Woche am selben Tag. Du kannst auch mehrere Tage wählen."
            : "\(ChoreFormat.schedule(recurrence: .weekly, weekdays: weekdays, intervalDays: 1)). Nach dem Abhaken ist der nächste gewählte Tag dran."
        return [text, dueHint].compactMap(\.self).joined(separator: " ")
    }

    /// Sieben Tage zum An- und Abwählen, mindestens einer bleibt gewählt.
    private var weekdayChooser: some View {
        let isLargeText = dynamicTypeSize.isAccessibilitySize
        // In einer Reihe höchstens 44 Punkte, damit sieben Kreise auch bei großer Schrift passen.
        let side = min(weekdaySize, isLargeText ? 56 : 44)
        let names = ["Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag", "Sonntag"]
        let chips = ForEach(1 ... 7, id: \.self) { day in
            let selected = WeekdayMask.contains(weekdays, day)
            let isLast = selected && WeekdayMask.days(weekdays).count == 1
            Button {
                guard !isLast else { return }
                withAnimation(.snappy) { weekdays ^= WeekdayMask.bit(day) }
            } label: {
                Text(ChoreFormat.weekdayShort[day - 1])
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
            .accessibilityLabel(names[day - 1])
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityHint(isLast ? "Mindestens ein Tag bleibt gewählt." : "")
            .sensoryFeedback(.selection, trigger: selected)
        }
        // Bei sehr großer Schrift zwei Reihen statt abgeschnittener Kreise.
        return Group {
            if isLargeText {
                VitaFlowLayout(spacing: VitaSpacing.xSmall) { chips }
            } else {
                HStack(spacing: 0) { chips }
            }
        }
        .padding(.vertical, VitaSpacing.xxSmall)
    }

    private var pointsSection: some View {
        Section {
            HStack(spacing: VitaSpacing.small) {
                ForEach(1 ... 5, id: \.self) { value in
                    Button {
                        withAnimation(.snappy) { points = value }
                    } label: {
                        VitaChip(title: "\(value)", isSelected: points == value, tint: accentColor)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(ChoreFormat.points(value))
                    .accessibilityAddTraits(points == value ? .isSelected : [])
                }
            }
            .padding(.vertical, VitaSpacing.xxSmall)
        } header: {
            Text("Punkte")
        } footer: {
            Text("Wer zuerst abhakt, bekommt sie. Geänderte Punkte gelten erst für künftige Erledigungen.")
        }
    }

    private var reminderSection: some View {
        Section {
            Toggle("Erinnern", systemImage: "bell", isOn: $hasReminder.animation(.snappy))
            if hasReminder {
                DatePicker("Uhrzeit", selection: $reminderTime, displayedComponents: .hourAndMinute)
            }
        } header: {
            Text("Erinnerung")
        } footer: {
            if hasReminder, recurrence.isCount {
                Text("Jedes iPhone im Haushalt erinnert erst, wenn es knapp wird: wenn nur noch so viele Tage bleiben, wie Haken fehlen. Hat jemand anderes schon abgehakt und du hast die App seitdem nicht geöffnet, kommt die Erinnerung trotzdem.")
            } else if hasReminder, isOnce {
                Text("Jedes iPhone im Haushalt erinnert am Datum, solange die Aufgabe offen ist. Hat jemand anderes schon abgehakt und du hast die App seitdem nicht geöffnet, kommt die Erinnerung trotzdem.")
            } else if hasReminder {
                Text("Jedes iPhone im Haushalt erinnert am Fälligkeitstag. Hat jemand anderes schon abgehakt und du hast die App seitdem nicht geöffnet, kommt die Erinnerung trotzdem.")
            }
        }
    }

    private var deletion: Binding<TodoTask?> {
        Binding(get: { askToDelete ? task : nil }, set: { if $0 == nil { askToDelete = false } })
    }

    private func save() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return }
        let today = PlainDay.string(from: .now)
        if let task {
            task.update(
                title: trimmedTitle,
                note: note,
                dueDate: hasDueDate && (!hasPlan || isOnce) ? dueDate : nil,
                priority: priority,
                symbolName: symbolName,
                colorName: colorName
            )
            if offersPoints {
                task.updateSchedule(
                    recurrence: recurrence, weekdays: weekdays, intervalDays: intervalDays, times: times, points: points,
                    reminderMinutes: offersReminder ? reminderMinutes : nil, today: today
                )
            }
        } else {
            // Wie im Tab „Aufgaben“: neue Aufgaben kommen ans Ende der Liste.
            let listID = list.id
            let existing = (try? modelContext.fetch(FetchDescriptor<TodoTask>(predicate: #Predicate { $0.listID == listID }))) ?? []
            let next = (existing.map(\.sortOrder).max() ?? -1) + 1
            let created = TodoTask(
                listID: list.id,
                title: trimmedTitle,
                note: note,
                dueDate: hasDueDate && (!hasPlan || isOnce) ? dueDate : nil,
                priority: priority,
                sortOrder: next
            )
            created.symbolName = symbolName
            created.colorName = colorName
            if offersPoints {
                created.updateSchedule(
                    recurrence: recurrence, weekdays: weekdays, intervalDays: intervalDays, times: times, points: points,
                    reminderMinutes: offersReminder ? reminderMinutes : nil, today: today
                )
            }
            modelContext.insert(created)
            list.updatedAt = .now
        }
        if PersistenceErrorReporter.save(modelContext, operation: "To-do speichern") {
            let wantsReminder = offersReminder && hasReminder
            let context = modelContext
            Task {
                if wantsReminder { _ = await HabitNotificationService.requestPermission() }
                await ChoreReminders.refresh(in: context)
            }
            onSaved()
            dismiss()
        }
    }
}
