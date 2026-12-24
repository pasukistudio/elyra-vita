import PasukiUI
import SwiftData
import SwiftUI
import UserNotifications

struct HabitsView: View {
    @Environment(\.modelContext) var modelContext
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
    /// Gerade für gestern Abgehakte bleiben stehen, bis man die Seite verlässt.
    @State private var caughtUpIDs: Set<UUID> = []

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

    var body: some View {
        // Einmal je Darstellung, nicht für jede Karte neu über alle Abschlüsse.
        let index = HabitCompletionIndex(completions, day: selectedDate)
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
                Section { progressCard(index) }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                yesterdaySection
                habitSection("Täglich", habits: dailyHabits, index: index)
                habitSection("Wöchentlich", habits: weeklyHabits, index: index)
                habitSection("Monatlich", habits: monthlyHabits, index: index)
                pauseSection
            }
            .vitaList()
            .onDisappear { caughtUpIDs = [] }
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

    private func dayProgress(_ index: HabitCompletionIndex) -> HabitProgress.Day {
        let progressHabits = TodayAgenda.progressHabits(activeHabits, completions: completions, on: selectedDate)
        return HabitProgress.Day(
            done: progressHabits.reduce(0) { $0 + (index.isDone($1.id) ? 1 : 0) },
            total: progressHabits.count,
            longestStreak: activeHabits.map {
                $0.currentStreak(on: selectedDate, completionDays: index.days(for: $0.id))
            }.max() ?? 0
        )
    }

    /// Tagesfortschritt oben: Ring „2/9“ in der Gewohnheiten-Farbe, daneben was offen ist.
    private func progressCard(_ index: HabitCompletionIndex) -> some View {
        let progress = dayProgress(index)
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

    // MARK: Gestern

    /// Nachholen, was gestern offen blieb. Ohne Offenes bleibt der Abschnitt weg.
    @ViewBuilder
    private var yesterdaySection: some View {
        if editMode?.wrappedValue.isEditing != true,
           let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: selectedDate) {
            let open = TodayAgenda.openHabits(
                activeHabits, completions: completions, on: yesterday, keeping: caughtUpIDs
            )
            if !open.isEmpty {
                Section("Gestern noch offen") {
                    // Eigene ID: Dieselbe Gewohnheit steht weiter unten noch einmal.
                    ForEach(open, id: \.yesterdayRowID) { habit in
                        yesterdayRow(habit, day: yesterday)
                    }
                }
            }
        }
    }

    private func yesterdayRow(_ habit: Habit, day: Date) -> some View {
        let done = HabitDayToggle.isDone(habit, on: day, completions: completions)
        return Button {
            caughtUpIDs.insert(habit.id)
            HabitDayToggle.toggle(habit, on: day, completions: completions, in: modelContext)
        } label: {
            HStack(spacing: VitaSpacing.medium) {
                VitaCheckmark(isOn: done, offStyle: AnyShapeStyle(Color.secondary.opacity(0.6)))
                    .font(.title3)
                if !dynamicTypeSize.isAccessibilitySize {
                    VitaSymbolBadge(systemImage: habit.displaySymbol, color: habit.displayColor.vitaReadable, size: 30)
                }
                Text(habit.name)
                    .strikethrough(done)
                    .foregroundStyle(done ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(habit.name), gestern")
        .accessibilityValue(done ? "Erledigt" : "Offen")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("habits.yesterdayRow")
    }

    @ViewBuilder
    private func habitSection(_ title: String, habits: [Habit], index: HabitCompletionIndex) -> some View {
        if !habits.isEmpty {
            Section {
                ForEach(habits) { habit in
                    habitCard(habit, index: index)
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

    private func habitCard(_ habit: Habit, index: HabitCompletionIndex) -> some View {
        let isCompleted = index.isDone(habit.id)
        return HabitCardView(
            habit: habit,
            selectedDate: selectedDate,
            completionDays: index.days(for: habit.id),
            isCompleted: isCompleted,
            onToggle: { toggle(habit, completed: isCompleted) },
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

    private func toggle(_ habit: Habit, completed: Bool) {
        // Ein vorhandener Haken wird zurückgenommen; neu gesetzt nur, wenn die Karte offen zeigte.
        if !HabitCompletionStore.setDone(
            false, habit: habit, day: selectedDate, completions: completions, in: modelContext
        ), !completed {
            HabitCompletionStore.setDone(true, habit: habit, day: selectedDate, completions: [], in: modelContext)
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

private extension Habit {
    var yesterdayRowID: String { "yesterday-\(id.uuidString)" }
}
