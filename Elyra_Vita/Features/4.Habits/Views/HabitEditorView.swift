import SwiftData
import SwiftUI

struct HabitEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.elyraAccentColor) private var accentColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let habit: Habit?
    @State private var name: String
    @State private var note: String
    @State private var recurrence: HabitRecurrence
    @State private var weekdaysMask: Int
    @State private var targetCount: Int
    @State private var preset: HabitTimePreset
    @State private var reminderTime: Date
    @State private var symbolName: String
    @State private var colorName: String
    @State private var symbolsExpanded = false
    @State private var saveErrorMessage: String?
    @FocusState private var focusedField: Field?
    @ScaledMetric(relativeTo: .subheadline) private var weekdaySize: CGFloat = 38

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

    init(habit: Habit? = nil) {
        self.habit = habit
        _name = State(initialValue: habit?.name ?? "")
        _note = State(initialValue: habit?.note ?? "")
        _recurrence = State(initialValue: habit?.recurrence ?? .daily)
        _weekdaysMask = State(initialValue: habit?.selectedWeekdaysMask ?? 0)
        _targetCount = State(initialValue: habit?.targetCount ?? 1)
        _preset = State(initialValue: habit?.timePreset ?? .morning)
        _symbolName = State(initialValue: habit?.symbolName ?? "")
        _colorName = State(initialValue: habit?.colorName ?? "")
        _reminderTime = State(
            initialValue: Calendar.current.date(
                from: habit?.reminderDateComponents ?? HabitTimePreset.morning.defaultComponents
            ) ?? .now
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: VitaSpacing.medium) {
                        VitaIconTile(systemImage: symbol, color: selectedColor.color, size: 44)
                            .animation(.snappy, value: symbol)
                        TextField("Name, z. B. Lesen", text: $name)
                            .font(.title3.weight(.semibold))
                            .focused($focusedField, equals: .name)
                            .submitLabel(.next)
                            .onSubmit { focusedField = .note }
                    }
                    .padding(.vertical, VitaSpacing.xxSmall)
                    TextField("Notiz (optional)", text: $note, axis: .vertical)
                        .focused($focusedField, equals: .note)
                }
                Section {
                    symbolPicker
                    colorPicker
                }
                Section("Wiederholung") {
                    Picker("Häufigkeit", selection: $recurrence) {
                        ForEach(HabitRecurrence.allCases) { Text($0.title).tag($0) }
                    }
                    if recurrence == .selectedDays {
                        weekdayPicker
                    } else if recurrence == .weekly || recurrence == .monthly {
                        Picker("Wie oft", selection: $targetCount) {
                            ForEach(1 ... (recurrence == .weekly ? 7 : 31), id: \.self) { count in
                                Text("\(count)× pro \(recurrence == .weekly ? "Woche" : "Monat")").tag(count)
                            }
                        }
                    }
                    Text(recurrenceDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("Erinnerung") {
                    Picker("Zeitpunkt", selection: $preset) {
                        ForEach(HabitTimePreset.allCases) { Text($0.title).tag($0) }
                    }
                    if preset == .noReminder {
                        EmptyView()
                    } else if preset == .custom {
                        DatePicker("Uhrzeit", selection: $reminderTime, displayedComponents: .hourAndMinute)
                    } else {
                        Text(reminderTime.formatted(date: .omitted, time: .shortened))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Gewohnheit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern", action: save)
                        .disabled(
                            name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || (recurrence == .selectedDays && weekdaysMask == 0)
                        )
                }
            }
            .onChange(of: preset) { _, newValue in
                if newValue != .custom, newValue != .noReminder {
                    reminderTime = Calendar.current.date(from: newValue.defaultComponents) ?? reminderTime
                }
            }
            .alert("Speichern fehlgeschlagen", isPresented: saveErrorPresented) {
                Button("OK", role: .cancel) { saveErrorMessage = nil }
            } message: {
                Text(saveErrorMessage ?? "Die Gewohnheit konnte nicht gespeichert werden.")
            }
        }
    }

    // MARK: Symbol und Farbe

    /// Zwei volle Reihen Farben wie im Prototyp; bei sehr großer Schrift weniger
    /// Spalten, damit jede Fläche 44 Punkte breit bleibt.
    private func gridColumns(_ count: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: VitaSpacing.xxSmall), count: count)
    }

    private var isLargeText: Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    private var symbolPicker: some View {
        DisclosureGroup(isExpanded: $symbolsExpanded) {
            LazyVGrid(columns: gridColumns(isLargeText ? 4 : 7), spacing: VitaSpacing.xxSmall) {
                ForEach(HabitSymbols.all, id: \.name) { item in
                    let selected = symbolName == item.name
                    Button {
                        symbolName = item.name
                        withAnimation(.snappy) { symbolsExpanded = false }
                    } label: {
                        Image(systemName: item.name)
                            .font(.title3)
                            // Symbole wachsen nur mäßig mit, sonst passen keine Spalten mehr.
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(selected ? selectedColor.color.vitaReadable : .primary)
                            .background(selected ? selectedColor.color.opacity(0.22) : .clear, in: Circle())
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.vertical, VitaSpacing.xSmall)
            if !symbolName.isEmpty {
                Button("Symbol nach Tageszeit") {
                    symbolName = ""
                    withAnimation(.snappy) { symbolsExpanded = false }
                }
            }
        } label: {
            Label {
                Text("Symbol ändern")
            } icon: {
                Image(systemName: symbol).foregroundStyle(selectedColor.color.vitaReadable)
            }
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

    // MARK: Wochentage

    private var weekdayPicker: some View {
        let symbols = Calendar.current.veryShortWeekdaySymbols
        let first = Calendar.current.firstWeekday
        let names = Calendar.current.standaloneWeekdaySymbols
        let side = min(weekdaySize, 56)
        // Bei sehr großer Schrift zwei Reihen statt abgeschnittener Kreise.
        return VitaFlowLayout(spacing: VitaSpacing.xSmall) {
            ForEach((0 ..< 7).map { (first - 1 + $0) % 7 + 1 }, id: \.self) { weekday in
                let selected = weekdaysMask & (1 << (weekday - 1)) != 0
                Button { weekdaysMask ^= 1 << (weekday - 1) } label: {
                    Text(symbols[weekday - 1])
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: side, height: side)
                        .foregroundStyle(selected ? accentColor.vitaOnColor : .primary)
                        .background(selected ? accentColor : Color.secondary.opacity(0.12), in: Circle())
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(names[weekday - 1])
                .accessibilityAddTraits(selected ? .isSelected : [])
                .sensoryFeedback(.selection, trigger: selected)
            }
        }
        .padding(.vertical, VitaSpacing.xxSmall)
    }

    private var recurrenceDescription: String {
        switch recurrence {
        case .daily: return "Jeden Tag"
        case .weekly: return "An beliebigen Tagen, \(targetCount)× pro Woche"
        case .monthly: return "An beliebigen Tagen, bis zu \(targetCount)× pro Monat"
        case .selectedDays:
            return weekdaysMask == 0
                ? "Bitte mindestens einen Tag auswählen"
                : "Nur an den markierten Tagen"
        }
    }

    private func save() {
        let components = Calendar.current.dateComponents([.hour, .minute], from: reminderTime)
        let hour = components.hour ?? 8
        let minute = components.minute ?? 0
        let configuration = HabitUpdateConfiguration(
            name: name,
            note: note,
            recurrence: recurrence,
            weekdaysMask: weekdaysMask,
            anchorDate: habit?.anchorDate ?? .now,
            targetCount: targetCount,
            preset: preset,
            hour: hour,
            minute: minute,
            symbolName: symbolName,
            colorName: colorName
        )
        if let habit {
            habit.update(with: configuration)
        } else {
            let newHabit = Habit(name: name, recurrence: recurrence, anchorDate: .now)
            newHabit.update(with: configuration)
            modelContext.insert(newHabit)
        }
        do {
            try modelContext.save()
            dismiss()
        } catch {
            modelContext.rollback()
            saveErrorMessage = error.localizedDescription
        }
    }

    private var saveErrorPresented: Binding<Bool> {
        Binding(
            get: { saveErrorMessage != nil },
            set: {
                if !$0 {
                    saveErrorMessage = nil
                }
            }
        )
    }
}
