import PasukiUI
import SwiftData
import SwiftUI
import UserNotifications

struct HabitsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.editMode) private var editMode
    @ScaledMetric(relativeTo: .title3) private var progressRingSize: CGFloat = 76
    @Query(sort: \Habit.updatedAt, order: .reverse) private var habits: [Habit]
    @Query var completions: [HabitCompletion]
    @Binding var showingNewHabit: Bool
    @State private var editingHabit: Habit?
    @State private var showingPauseAll = false
    @State var deletingHabit: Habit?
    @State var saveErrorMessage: String?
    @State var notificationMessage: String?

    init(showingNewHabit: Binding<Bool>) {
        _showingNewHabit = showingNewHabit
        _completions = Query(sort: \HabitCompletion.day, order: .forward)
    }

    var activeHabits: [Habit] {
        habits.filter { !$0.isArchived }.sorted { $0.isBeforeByTime($1, on: selectedDate) }
    }

    private var selectedDate: Date {
        Date()
    }

    private var dailyHabits: [Habit] {
        activeHabits.filter { $0.recurrence == .daily }
    }

    private var weeklyHabits: [Habit] {
        activeHabits.filter { $0.recurrence == .weekly || $0.recurrence == .selectedDays }
    }

    private var monthlyHabits: [Habit] {
        activeHabits.filter { $0.recurrence == .monthly || $0.recurrence == .monthDay }
    }

    private var completionDaysByHabit: [UUID: [Date]] {
        Dictionary(grouping: completions, by: \.habitID).mapValues { records in
            Array(Set(records.map { Calendar.current.startOfDay(for: $0.day) }))
        }
    }

    private func completionDays(for habit: Habit) -> [Date] {
        completionDaysByHabit[habit.id] ?? []
    }

    private var progressHabits: [Habit] {
        TodayAgenda.progressHabits(activeHabits, completions: completions, on: selectedDate)
    }

    private var progressTotal: Int {
        progressHabits.count
    }

    private var completedCount: Int {
        progressHabits.reduce(0) { total, habit in
            total + (isCompleted(habit) ? 1 : 0)
        }
    }

    var body: some View {
        Group {
            if activeHabits.isEmpty {
                VStack(spacing: 0) {
                VitaRootHeader()
                    .padding(.horizontal, VitaSpacing.page)
                    .padding(.top, VitaSpacing.emptyPageTop)
                VitaEmptyState(
                    title: "Noch keine Gewohnheit",
                    systemImage: "sun.max.fill",
                    message: "Lege deine erste Gewohnheit an, zum Beispiel Wasser trinken oder Lesen.",
                    tint: VitaPalette.habits
                ) {
                    Button("Gewohnheit anlegen") { showingNewHabit = true }
                        .buttonStyle(.vitaProminent)
                }
                }
            } else {
            List {
                VitaRootHeaderSection()
                Section { progressCard }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                habitSection("Täglich", habits: dailyHabits)
                habitSection("Wöchentlich", habits: weeklyHabits)
                habitSection("Monatlich", habits: monthlyHabits)
                pauseSection
            }
            .vitaList()
            // „Reihenfolge ändern“ steht im Plus-Menü der Kopfzeile (ContentView).
            }
        }
        .sheet(isPresented: $showingNewHabit) { HabitEditorView().presentationDetents([.large]).vitaSheetBackground() }
        .sheet(isPresented: $showingPauseAll) {
            HabitPauseAllView(habits: activeHabits).presentationDetents([.medium, .large]).vitaSheetBackground()
        }
        .sheet(item: $editingHabit) { HabitEditorView(habit: $0).presentationDetents([.large]).vitaSheetBackground() }
        .vitaDeleteConfirmation("Gewohnheit löschen?", item: $deletingHabit) { habit in
            Text("\"\(habit.name)\" wird dauerhaft entfernt.")
        } delete: { habit in
            delete(habit)
        }
        .vitaMessageAlert("Änderung konnte nicht gespeichert werden", message: $saveErrorMessage, fallback: "Bitte versuche es erneut.")
        .vitaMessageAlert("Erinnerungen", message: $notificationMessage)
        .task {
            deduplicateCompletions()
            await HabitAutoCheckService.shared.refresh(in: modelContext)
            await rescheduleNotifications()
        }
        .onChange(of: habits.map(\.updatedAt)) { _, _ in Task { await rescheduleNotifications() } }
        .onChange(of: completions.map(\.updatedAt)) { _, _ in Task { await rescheduleNotifications() } }
    }

    /// Löscht die Gewohnheit samt ihren Abschlüssen.
    private func delete(_ habit: Habit) {
        do {
            let habitID = habit.id
            let descriptor = FetchDescriptor<HabitCompletion>(predicate: #Predicate { completion in
                completion.habitID == habitID
            })
            for completion in try modelContext.fetch(descriptor) {
                modelContext.delete(completion)
            }
            modelContext.delete(habit)
            if PersistenceErrorReporter.save(modelContext, operation: "Habit löschen") {
                deletingHabit = nil
            }
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private var dayProgress: HabitProgress.Day {
        HabitProgress.Day(
            done: completedCount,
            total: progressTotal,
            longestStreak: activeHabits.map {
                $0.currentStreak(on: selectedDate, completionDays: completionDays(for: $0))
            }.max() ?? 0
        )
    }

    /// Tagesfortschritt oben: Ring „2/9“ in der Gewohnheiten-Farbe, daneben was offen ist.
    private var progressCard: some View {
        let progress = dayProgress
        // Bei sehr großer Schrift steht der Ring über dem Text statt daneben.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 16))
        let side = min(progressRingSize, 110)
        let ringColor = VitaPalette.habits.vitaSymbolFill
        return layout {
            ZStack {
                Circle().stroke(ringColor.opacity(0.18), lineWidth: 10)
                Circle()
                    .trim(from: 0, to: progress.fraction)
                    .stroke(ringColor.gradient, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.smooth, value: progress.fraction)
                Group {
                    if progress.allDone {
                        Image(systemName: "checkmark")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(VitaPalette.habits.vitaReadable)
                    } else {
                        Text("\(progress.done)/\(progress.total)")
                            .font(.headline.monospacedDigit())
                            .contentTransition(.numericText())
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 12)
            }
            .frame(width: side, height: side)
            VStack(alignment: .leading, spacing: 4) {
                Text(progress.title)
                    .font(.title3.weight(.bold))
                    .contentTransition(.numericText())
                Text(progress.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .animation(.smooth, value: progress.done)
        .padding(VitaMetrics.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .vitaCardBackground()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Gewohnheiten heute")
        .accessibilityValue("\(progress.done) von \(progress.total) erledigt. \(progress.title). \(progress.subtitle)")
    }

    @ViewBuilder
    private func habitSection(_ title: String, habits: [Habit]) -> some View {
        if !habits.isEmpty {
            Section {
                ForEach(habits) { habit in
                    habitCard(habit)
                }
                .onMove { source, destination in
                    move(habits, from: source, to: destination)
                }
            } header: {
                Text(title)
            } footer: {
                if habits.count > 1, editMode?.wrappedValue.isEditing == true {
                    Text("Sortiert nach Uhrzeit. Ziehen ordnet Gewohnheiten mit gleicher Uhrzeit.")
                }
            }
        }
    }

    /// Legt die neue Reihenfolge fest. Die Uhrzeit bleibt der erste Schlüssel:
    /// Gewohnheiten mit verschiedenen Zeiten springen auf ihren Platz zurück.
    private func move(_ habits: [Habit], from source: IndexSet, to destination: Int) {
        var reordered = habits
        reordered.move(fromOffsets: source, toOffset: destination)
        for (index, habit) in reordered.enumerated() where habit.sortOrder != index {
            habit.sortOrder = index
            habit.updatedAt = .now
        }
        PersistenceErrorReporter.save(modelContext, operation: "Reihenfolge ändern") { message in
            saveErrorMessage = message
        }
    }

    private func habitCard(_ habit: Habit) -> some View {
        HabitCardView(
            habit: habit,
            selectedDate: selectedDate,
            completionDays: completionDays(for: habit),
            isCompleted: isCompleted(habit),
            onToggle: { toggle(habit, completed: isCompleted(habit)) },
            onEdit: { editingHabit = habit },
            onDelete: { deletingHabit = habit },
            onEndPause: { endPause(of: [habit]) }
        )
    }

    // MARK: Pause

    /// Heute pausierte Gewohnheiten.
    private var pausedHabits: [Habit] {
        activeHabits.filter { $0.isPaused(on: selectedDate) }
    }

    /// „Alle pausieren“ für Urlaub oder Krankheit; laufen Pausen, auch der Weg zurück.
    @ViewBuilder
    private var pauseSection: some View {
        if editMode?.wrappedValue.isEditing != true {
            let paused = pausedHabits
            Section {
                if !paused.isEmpty {
                    Button("Alle wieder aufnehmen", systemImage: "play.circle") {
                        endPause(of: paused)
                    }
                    .accessibilityIdentifier("habits.resumeAll")
                }
                if paused.count < activeHabits.count {
                    Button("Alle pausieren", systemImage: "pause.circle") {
                        showingPauseAll = true
                    }
                    .accessibilityIdentifier("habits.pauseAll")
                }
            } header: {
                Text("Pause")
            } footer: {
                Text(pauseFooter(pausedCount: paused.count))
            }
        }
    }

    private func pauseFooter(pausedCount: Int) -> String {
        switch pausedCount {
        case 0:
            return "Im Urlaub oder krank? Pausierte Gewohnheiten erinnern nicht, und deine Serien bleiben erhalten."
        case activeHabits.count:
            return "Alle Gewohnheiten sind pausiert. Deine Serien ruhen und laufen danach weiter."
        case 1:
            return "1 Gewohnheit ist pausiert. Deine Serie ruht und läuft danach weiter."
        default:
            return "\(pausedCount) Gewohnheiten sind pausiert. Deine Serien ruhen und laufen danach weiter."
        }
    }

    /// Beendet die heute laufende Pause; vergangene Pausentage bleiben geschützt.
    private func endPause(of habits: [Habit]) {
        for habit in habits {
            habit.endPause(today: selectedDate)
        }
        PersistenceErrorReporter.save(modelContext, operation: "Pause beenden") { message in
            saveErrorMessage = message
        }
    }

    private func isCompleted(_ habit: Habit) -> Bool {
        completions.contains { $0.habitID == habit.id && Calendar.current.isDate($0.day, inSameDayAs: selectedDate) }
    }

    private func toggle(_ habit: Habit, completed: Bool) {
        let matchingCompletions = completions.filter {
            $0.habitID == habit.id && Calendar.current.isDate($0.day, inSameDayAs: selectedDate)
        }
        if let completion = matchingCompletions.first {
            modelContext.delete(completion)
            for duplicate in matchingCompletions.dropFirst() {
                modelContext.delete(duplicate)
            }
            habit.noteManualUncheck(on: selectedDate)
        } else if !completed {
            modelContext.insert(HabitCompletion(habitID: habit.id, day: selectedDate))
        }
        PersistenceErrorReporter.save(modelContext, operation: "Habit-Abschluss ändern") { message in
            saveErrorMessage = message
        }
    }

    private func deduplicateCompletions() {
        do {
            if try HabitCompletionStore.removeDuplicates(in: modelContext) {
                PersistenceErrorReporter.save(modelContext, operation: "Doppelte Habit-Abschlüsse bereinigen")
            }
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }
}
