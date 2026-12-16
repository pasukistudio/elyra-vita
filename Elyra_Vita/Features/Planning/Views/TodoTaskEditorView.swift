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
    @State private var weekday: Int
    @State private var intervalDays: Int
    @State private var points: Int
    @State private var hasReminder: Bool
    @State private var reminderTime: Date
    @FocusState private var titleFocused: Bool
    @Environment(\.elyraAccentColor) private var accentColor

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

    init(list: TodoList, task: TodoTask? = nil) {
        self.list = list
        self.task = task
        _title = State(initialValue: task?.title ?? "")
        _note = State(initialValue: task?.note ?? "")
        _hasDueDate = State(initialValue: task?.dueDate != nil)
        _dueDate = State(initialValue: task?.dueDate ?? .now)
        _priority = State(initialValue: task?.priority ?? 1)
        let today = PlainDay.string(from: .now)
        _recurrence = State(initialValue: task?.recurrence ?? (list.countsPoints ? .weekly : .none))
        _weekday = State(initialValue: task?.weekday ?? PlainDay.isoWeekday(of: today) ?? 6)
        _intervalDays = State(initialValue: task?.recurrence == .interval ? task?.intervalDays ?? 2 : 2)
        _points = State(initialValue: task?.points ?? 1)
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

    private var isRecurring: Bool {
        offersPoints && recurrence != .none
    }

    private var reminderMinutes: Int? {
        guard hasReminder else { return nil }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: reminderTime)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// Wann die Aufgabe als Nächstes fällig ist, nach dem Speichern.
    private var dueHint: String? {
        guard isRecurring else { return nil }
        let today = PlainDay.string(from: .now)
        let unchanged = task.map { task in
            task.recurrence == recurrence && task.nextDue != nil
                && (recurrence != .weekly || task.weekday == weekday)
                && (recurrence != .interval || task.intervalDays == intervalDays)
        } ?? false
        let due = unchanged ? task?.nextDue
            : TodoRecurrenceRules.firstDue(recurrence: recurrence, weekday: weekday, today: today)
        guard let due, let date = PlainDay.date(from: due) else { return nil }
        let text = ChoreFormat.day(date)
        let sentence = text.hasSuffix(".") ? text : text + "."
        return unchanged ? "Als Nächstes fällig: \(sentence)" : "Zuerst fällig: \(sentence)"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: VitaSpacing.medium) {
                        VitaIconTile(systemImage: "checklist", color: VitaPalette.tasks, size: 40)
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

                if isRecurring {
                    pointsSection
                    reminderSection
                }

                if !isRecurring {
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
            .navigationTitle(task == nil ? "Neue Aufgabe" : "Aufgabe")
            .navigationBarTitleDisplayMode(.inline)
            .task { if task == nil { titleFocused = true } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(task == nil ? "Anlegen" : "Speichern") { save() }
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    // MARK: - Haushaltspunkte

    private var recurrenceSection: some View {
        Section {
            Picker("Wiederholung", selection: $recurrence.animation(.snappy)) {
                ForEach(TodoRecurrence.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch recurrence {
            case .weekly:
                Picker("Wochentag", selection: $weekday.animation(.snappy)) {
                    ForEach(1 ... 7, id: \.self) { day in
                        Text(ChoreFormat.weekdayShort[day - 1])
                            .accessibilityLabel(ChoreFormat.schedule(recurrence: .weekly, weekday: day, intervalDays: 1))
                            .tag(day)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            case .interval:
                Stepper(value: $intervalDays, in: 1 ... 365) {
                    Text(ChoreFormat.schedule(recurrence: .interval, weekday: nil, intervalDays: intervalDays))
                        .monospacedDigit()
                }
            case .none:
                EmptyView()
            }
        } header: {
            Text("Wiederholung")
        } footer: {
            switch recurrence {
            case .none: Text("Einmalige Aufgaben bringen keine Punkte.")
            case .weekly: Text(["Jede Woche am selben Tag.", dueHint].compactMap(\.self).joined(separator: " "))
            case .interval: Text(["Gezählt ab dem letzten Erledigen.", dueHint].compactMap(\.self).joined(separator: " "))
            }
        }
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
            if hasReminder {
                Text("Jedes iPhone im Haushalt erinnert am Fälligkeitstag. Hat jemand anderes schon abgehakt und du hast die App seitdem nicht geöffnet, kommt die Erinnerung trotzdem.")
            }
        }
    }

    private func save() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return }
        let today = PlainDay.string(from: .now)
        if let task {
            task.update(
                title: trimmedTitle,
                note: note,
                dueDate: hasDueDate && !isRecurring ? dueDate : nil,
                priority: priority
            )
            if offersPoints {
                task.updateSchedule(
                    recurrence: recurrence, weekday: weekday, intervalDays: intervalDays, points: points,
                    reminderMinutes: isRecurring ? reminderMinutes : nil, today: today
                )
            }
        } else {
            // Wie auf der Planungsseite: neue Aufgaben kommen ans Ende der Liste.
            let listID = list.id
            let existing = (try? modelContext.fetch(FetchDescriptor<TodoTask>(predicate: #Predicate { $0.listID == listID }))) ?? []
            let next = (existing.map(\.sortOrder).max() ?? -1) + 1
            let created = TodoTask(
                listID: list.id,
                title: trimmedTitle,
                note: note,
                dueDate: hasDueDate && !isRecurring ? dueDate : nil,
                priority: priority,
                sortOrder: next
            )
            if offersPoints {
                created.updateSchedule(
                    recurrence: recurrence, weekday: weekday, intervalDays: intervalDays, points: points,
                    reminderMinutes: isRecurring ? reminderMinutes : nil, today: today
                )
            }
            modelContext.insert(created)
            list.updatedAt = .now
        }
        if PersistenceErrorReporter.save(modelContext, operation: "To-do speichern") {
            let wantsReminder = isRecurring && hasReminder
            let context = modelContext
            Task {
                if wantsReminder { _ = await HabitNotificationService.requestPermission() }
                await ChoreReminders.refresh(in: context)
            }
            dismiss()
        }
    }
}
