import PasukiUI
import SwiftData
import SwiftUI
import UserNotifications

struct HabitsView: View {
    @Environment(\.elyraAccentColor) private var accentColor
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title3) private var progressRingSize: CGFloat = 72
    @Query(sort: \Habit.updatedAt, order: .reverse) private var habits: [Habit]
    @Query var completions: [HabitCompletion]
    @Binding var showingNewHabit: Bool
    @State private var editingHabit: Habit?
    @State var deletingHabit: Habit?
    @State var saveErrorMessage: String?
    @State var notificationMessage: String?

    init(showingNewHabit: Binding<Bool>) {
        _showingNewHabit = showingNewHabit
        _completions = Query(sort: \HabitCompletion.day, order: .forward)
    }

    var activeHabits: [Habit] {
        habits.filter { !$0.isArchived }.sorted { $0.isBeforeByTime($1) }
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
        activeHabits.filter { $0.recurrence == .monthly }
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
        activeHabits.filter { habit in
            switch habit.recurrence {
            case .daily:
                return true
            case .selectedDays:
                return habit.isDue(on: selectedDate, completionDays: completionDays(for: habit))
            case .weekly, .monthly:
                // Wochen- und Monatsziele sind keine Tagesaufgaben. Sie
                // dürfen deshalb den Tagesfortschritt nicht vergrößern.
                return false
            }
        }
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
                VitaEmptyState(
                    title: "Noch keine Gewohnheit",
                    systemImage: "sun.max.fill",
                    message: "Lege deine erste Gewohnheit an, zum Beispiel Wasser trinken oder Lesen.",
                    tint: VitaPalette.streak
                ) {
                    Button("Gewohnheit anlegen") { showingNewHabit = true }
                        .buttonStyle(.vitaProminent)
                }
            } else {
            List {
                Section { progressCard }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                habitSection("Täglich", habits: dailyHabits)
                habitSection("Wöchentlich", habits: weeklyHabits)
                habitSection("Monatlich", habits: monthlyHabits)
            }
            .vitaList()
            // „Reihenfolge ändern“ steht im Plus-Menü der Kopfzeile (ContentView).
            }
        }
        .sheet(isPresented: $showingNewHabit) { HabitEditorView().presentationDetents([.medium, .large]) }
        .sheet(item: $editingHabit) { HabitEditorView(habit: $0).presentationDetents([.medium, .large]) }
        .confirmationDialog("Gewohnheit löschen?", isPresented: deletingAlert, titleVisibility: .visible, presenting: deletingHabit) { habit in
            Button("Löschen", role: .destructive) {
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
            Button("Abbrechen", role: .cancel) { deletingHabit = nil }
        } message: { habit in Text("\"\(habit.name)\" wird dauerhaft entfernt.") }
        .alert("Änderung konnte nicht gespeichert werden", isPresented: saveErrorPresented) {
            Button("OK", role: .cancel) { saveErrorMessage = nil }
        } message: {
            Text(saveErrorMessage ?? "Bitte versuche es erneut.")
        }
        .alert("Erinnerungen", isPresented: notificationPresented) {
            Button("OK", role: .cancel) { notificationMessage = nil }
        } message: {
            Text(notificationMessage ?? "")
        }
        .task {
            deduplicateCompletions()
            await rescheduleNotifications()
        }
        .onChange(of: habits.map(\.updatedAt)) { _, _ in Task { await rescheduleNotifications() } }
        .onChange(of: completions.map(\.updatedAt)) { _, _ in Task { await rescheduleNotifications() } }
    }

    private var progressCard: some View {
        let fraction = progressTotal == 0 ? 0 : Double(completedCount) / Double(progressTotal)
        let allDone = completedCount == progressTotal && progressTotal > 0
        // Bei sehr großer Schrift steht der Ring über dem Text statt daneben.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 18))
        return layout {
            ZStack {
                Circle().stroke(accentColor.opacity(0.18), lineWidth: 10)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(accentColor, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.3), value: fraction)
                Image(systemName: allDone ? "checkmark" : "sun.max.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(allDone ? accentColor : VitaPalette.streak)
            }
            .frame(width: min(progressRingSize, 110), height: min(progressRingSize, 110))
            VStack(alignment: .leading, spacing: 4) {
                Text("\(completedCount) von \(progressTotal) erledigt")
                    .font(.title3.weight(.bold))
                Text(allDone ? "Alles geschafft für heute" : "Dein Tagesfortschritt")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .vitaCardBackground()
        .accessibilityElement(children: .combine)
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
                if habits.count > 1 {
                    Text("Sortiert nach Uhrzeit. Bei gleicher Uhrzeit legst du die Reihenfolge über „Reihenfolge ändern“ im Plus-Menü und Ziehen fest.")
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
            onDelete: { deletingHabit = habit }
        )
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
