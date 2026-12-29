import Combine
import SwiftData
import SwiftUI

// MARK: - HabitsView

/// Der Tab „Gewohnheiten“: Kopfkarte mit der Woche, dann was heute offen und
/// geschafft ist, Ziele der Woche und des Monats, freie Tage und Pausen. Ein
/// Tipp hakt ab, „Bearbeiten“ macht daraus Ändern und Ordnen.
struct HabitsView: View {
    @Environment(\.modelContext) var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \Habit.updatedAt, order: .reverse) private var habits: [Habit]
    @Query(sort: \HabitCompletion.day) private var completions: [HabitCompletion]
    /// Folgt dem Tageswechsel, auch wenn die Seite über Nacht offen bleibt.
    @State private var today = Date()
    @State private var isEditing = false
    @State private var showingNewHabit = false
    @State private var editingHabit: Habit?
    @State private var showingPauseAll = false
    @State private var deletingHabit: Habit?
    /// Im Blatt gelöscht; entfernt wird erst, wenn es zu ist und nichts mehr darauf zugreift.
    @State private var removedInEditor: Habit?
    @State private var saveErrorMessage: String?
    @State var notificationMessage: String?
    /// Gerade Nachgeholte lassen sich zurücknehmen, bis man die Seite verlässt.
    @State private var caughtUpIDs: Set<UUID> = []

    var activeHabits: [Habit] {
        habits.filter { !$0.isArchived }.sorted { $0.isBeforeByTime($1, on: today) }
    }

    var body: some View {
        let active = activeHabits
        Group {
            if active.isEmpty {
                VitaEmptyState(
                    title: "Noch keine Gewohnheit",
                    systemImage: "repeat",
                    message: "Lege deine erste Gewohnheit an, zum Beispiel jeden Tag lesen.",
                    tint: VitaTone.habits.text
                ) {
                    Button("Gewohnheit anlegen") { showingNewHabit = true }
                        .buttonStyle(.vitaProminent)
                }
            } else {
                list(active)
            }
        }
        .onDisappear {
            caughtUpIDs = []
            isEditing = false
        }
        .onChange(of: active.isEmpty) { _, isEmpty in if isEmpty { isEditing = false } }
        .onChange(of: scenePhase) { _, phase in if phase == .active { followDayChange() } }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            followDayChange()
        }
        .sheet(isPresented: $showingNewHabit) { HabitEditorView().vitaSheet([.large]) }
        .sheet(isPresented: $showingPauseAll) {
            HabitPauseAllView(habits: active).vitaSheet([.medium, .large])
        }
        .sheet(item: $editingHabit, onDismiss: removeAfterEditor) { habit in
            HabitEditorView(habit: habit) { removedInEditor = habit }.vitaSheet([.large])
        }
        .vitaDeleteConfirmation("Gewohnheit löschen?", item: $deletingHabit, style: .alert) { habit in
            Text("\"\(habit.name)\" wird mit allen Haken dauerhaft entfernt.")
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

    private func followDayChange() {
        guard !Calendar.current.isDateInToday(today) else { return }
        today = .now
        caughtUpIDs = []
    }

    // MARK: Liste

    private func list(_ active: [Habit]) -> some View {
        // Einmal je Darstellung, nicht für jede Zeile neu über alle Abschlüsse.
        let index = HabitCompletionIndex(completions, day: today)
        let groups = HabitDayGroups(active, index: index, today: today)
        let page = Page(active: active, index: index, missedYesterday: missedYesterday(active))
        return List {
            HabitWeekCard(
                week: HabitProgress.week(active, index: index, today: today),
                streakText: HabitProgress.longestStreakText(active, index: index, today: today)
            )
            Section {
                rows(groups.open, page: page)
                newHabitRow
            } header: {
                VitaEditHeader(title: openTitle(groups), isEditing: $isEditing)
            } footer: {
                if isEditing, active.count > 1 {
                    Text("Sortiert nach Uhrzeit. Ziehen ordnet Gewohnheiten mit gleicher Uhrzeit.")
                }
            }
            .listRowBackground(VitaPalette.card)
            section("Heute geschafft", groups.done, page: page)
            section("Diese Woche", groups.week, page: page)
            section("Diesen Monat", groups.month, page: page)
            section("Heute nicht dran", groups.resting, page: page)
            pauseSection(groups.paused, page: page)
        }
        .vitaList()
        // Griffe nur, wo es etwas zu ziehen gibt.
        .environment(\.editMode, .constant(isEditing && active.count > 1 ? .active : .inactive))
    }

    /// Was jede Zeile braucht, einmal berechnet.
    private struct Page {
        let active: [Habit]
        let index: HabitCompletionIndex
        let missedYesterday: Set<UUID>
    }

    private var yesterday: Date? {
        Calendar.current.date(byAdding: .day, value: -1, to: today)
    }

    private func missedYesterday(_ active: [Habit]) -> Set<UUID> {
        guard let yesterday else { return [] }
        return Set(TodayAgenda.openHabits(active, completions: completions, on: yesterday).map(\.id))
    }

    private func openTitle(_ groups: HabitDayGroups) -> String {
        if !groups.open.isEmpty { return "Heute noch offen" }
        return groups.done.isEmpty ? "Heute" : "Für heute alles geschafft"
    }

    private var newHabitRow: some View {
        Button { showingNewHabit = true } label: {
            HStack(spacing: VitaSpacing.medium) {
                Image(systemName: "plus")
                    .font(.body.bold())
                    .frame(minWidth: 44)
                Text("Neue Gewohnheit")
                    .fontWeight(.medium)
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.tint)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(.vertical, 4)
        .accessibilityIdentifier("habits.add")
    }

    @ViewBuilder
    private func section(_ title: String, _ habits: [Habit], page: Page) -> some View {
        if !habits.isEmpty {
            Section {
                rows(habits, page: page)
            } header: {
                VitaListTitle(title: title)
            }
            .listRowBackground(VitaPalette.card)
        }
    }

    private func rows(_ habits: [Habit], page: Page) -> some View {
        ForEach(habits) { row($0, page: page) }
            .onMove { HabitEditing.move(habits, in: page.active, from: $0, to: $1, context: modelContext) }
    }

    private func row(_ habit: Habit, page: Page) -> some View {
        HabitRow(
            habit: habit,
            today: today,
            days: page.index.days(for: habit.id),
            isDone: page.index.isDone(habit.id),
            yesterday: page.missedYesterday.contains(habit.id) ? .missed
                : caughtUpIDs.contains(habit.id) ? .caughtUp : .settled,
            isEditing: isEditing,
            onToggle: {
                HabitEditing.toggle(habit, on: today, message: "„\(habit.name)“ geschafft", in: modelContext)
            },
            onYesterday: {
                guard let yesterday else { return }
                caughtUpIDs.insert(habit.id)
                HabitEditing.toggle(habit, on: yesterday, message: "„\(habit.name)“ für gestern nachgeholt", in: modelContext)
            },
            onEndPause: { endPause(of: [habit]) },
            onEdit: { editingHabit = habit },
            onDelete: { deletingHabit = habit }
        )
    }

    // MARK: Pause

    /// Pausierte und „Alle pausieren“ für Urlaub oder Krankheit, samt dem Weg zurück.
    @ViewBuilder
    private func pauseSection(_ paused: [Habit], page: Page) -> some View {
        // Auch heute schon Abgehakte können pausiert sein.
        let allPaused = page.active.filter { $0.isPaused(on: today) }
        if !paused.isEmpty || !isEditing {
            Section {
                rows(paused, page: page)
                if !isEditing {
                    if allPaused.count > 1 {
                        Button("Alle wieder aufnehmen", systemImage: "play.circle") { endPause(of: allPaused) }
                            .accessibilityIdentifier("habits.resumeAll")
                    }
                    if allPaused.count < page.active.count {
                        Button("Alle pausieren", systemImage: "pause.circle") { showingPauseAll = true }
                            .accessibilityIdentifier("habits.pauseAll")
                    }
                }
            } header: {
                VitaListTitle(title: paused.isEmpty ? "Pause" : "Pausiert")
            } footer: {
                Text(allPaused.isEmpty
                    ? "Im Urlaub oder krank? Pausierte Gewohnheiten erinnern nicht, und deine Serien bleiben erhalten."
                    : "Keine Erinnerungen in der Pause. Deine Serien ruhen und laufen danach weiter.")
            }
            .listRowBackground(VitaPalette.card)
        }
    }

    /// Beendet die heute laufende Pause; vergangene Pausentage bleiben geschützt.
    private func endPause(of habits: [Habit]) {
        withAnimation(.snappy) { habits.forEach { $0.endPause(today: today) } }
        PersistenceErrorReporter.save(modelContext, operation: "Pause beenden") { saveErrorMessage = $0 }
    }

    // MARK: Löschen und Aufräumen

    private func removeAfterEditor() {
        guard let habit = removedInEditor else { return }
        removedInEditor = nil
        delete(habit)
    }

    private func delete(_ habit: Habit) {
        do {
            try withAnimation { try HabitEditing.delete(habit, in: modelContext) }
        } catch {
            saveErrorMessage = error.localizedDescription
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
