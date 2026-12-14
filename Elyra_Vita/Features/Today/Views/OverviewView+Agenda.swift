import SwiftData
import SwiftUI

// MARK: - Karten der Heute-Seite: Gewohnheiten und Aufgaben

extension OverviewView {
    // MARK: Gewohnheiten

    /// Nur die am gewählten Tag fälligen Gewohnheiten. Ohne fällige bleibt die Karte weg.
    @ViewBuilder
    var habitsCard: some View {
        let due = TodayAgenda.dueHabits(habits, completions: habitCompletions, on: selectedDate)
        let counted = TodayAgenda.progressHabits(habits, completions: habitCompletions, on: selectedDate)
        if !due.isEmpty {
            VStack(alignment: .leading, spacing: VitaSpacing.xxSmall) {
                VitaSectionHeader(
                    title: "Gewohnheiten",
                    detail: "\(counted.filter(isDone).count) von \(counted.count)",
                    systemImage: TodayCard.habits.systemImage,
                    color: VitaPalette.habits
                )
                .padding(.bottom, VitaSpacing.xSmall)
                ForEach(due) { habit in
                    agendaRow(
                        title: habit.name,
                        detail: habit.reminderTimeOrNil(on: selectedDate),
                        isDone: isDone(habit),
                        isWarning: false,
                        symbol: (habit.displaySymbol, habit.displayColor),
                        health: healthDetail(habit)
                    ) { toggle(habit) }
                }
            }
            .vitaCard()
        }
    }

    /// Stand der Health-Automatik, nur für heute und nur mit gelesenem Wert.
    private func healthDetail(_ habit: Habit) -> String? {
        guard habit.hasHealthAutomation, let metric = habit.autoMetric else { return nil }
        if isDone(habit), habit.isAutoChecked(on: selectedDate) {
            return HabitAutoCheckService.shared.progressText(for: habit, on: selectedDate)
                .map { "Automatisch · \($0)" } ?? "Automatisch abgehakt"
        }
        return HabitAutoCheckService.shared.progressText(for: habit, on: selectedDate)
            ?? "Ziel: \(metric.targetText(habit.autoTarget))"
    }

    private func isDone(_ habit: Habit) -> Bool {
        habitCompletions.contains {
            $0.habitID == habit.id && Calendar.current.isDate($0.day, inSameDayAs: selectedDate)
        }
    }

    private func toggle(_ habit: Habit) {
        let matching = habitCompletions.filter {
            $0.habitID == habit.id && Calendar.current.isDate($0.day, inSameDayAs: selectedDate)
        }
        withAnimation(.snappy) {
            if matching.isEmpty {
                modelContext.insert(HabitCompletion(habitID: habit.id, day: selectedDate))
            } else {
                matching.forEach(modelContext.delete)
                habit.noteManualUncheck(on: selectedDate)
            }
        }
        PersistenceErrorReporter.save(modelContext, operation: "Habit-Abschluss ändern")
        // Sonst käme die Erinnerung für eine schon abgehakte Gewohnheit trotzdem.
        Task { await HabitAutoCheckService.shared.reschedule(modelContext) }
    }

    // MARK: Aufgaben heute

    /// Fällige und überfällige Aufgaben aus allen Listen. Ohne Listen bleibt die Karte weg.
    @ViewBuilder
    var tasksCard: some View {
        let activeLists = todoLists.filter { !$0.isArchived }
        if !activeLists.isEmpty {
            let due = TodayAgenda.dueTasks(todoTasks, lists: activeLists, on: selectedDate)
            let names = Dictionary(activeLists.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            VStack(alignment: .leading, spacing: VitaSpacing.xxSmall) {
                VitaSectionHeader(
                    title: "Aufgaben heute",
                    detail: due.isEmpty ? nil : "\(due.filter(\.isCompleted).count) von \(due.count)",
                    systemImage: TodayCard.tasks.systemImage,
                    color: VitaPalette.tasks
                )
                .padding(.bottom, VitaSpacing.xSmall)
                if due.isEmpty {
                    Label("Alles erledigt für heute", systemImage: "checkmark.circle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(minHeight: 44)
                } else {
                    ForEach(due) { task in
                        agendaRow(
                            title: task.title,
                            detail: taskDetail(task, listName: activeLists.count > 1 ? names[task.listID] : nil),
                            isDone: task.isCompleted,
                            isWarning: TodayAgenda.isOverdue(task, on: selectedDate)
                        ) { toggle(task) }
                    }
                }
            }
            .vitaCard()
        }
    }

    /// Listenname (bei mehreren Listen) und bei überfälligen Aufgaben das Datum.
    private func taskDetail(_ task: TodoTask, listName: String?) -> String? {
        var parts: [String] = []
        if let listName { parts.append(listName) }
        if TodayAgenda.isOverdue(task, on: selectedDate), let due = task.dueDate {
            parts.append(due.formatted(.dateTime.day().month(.abbreviated).locale(VitaFormat.locale)))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func toggle(_ task: TodoTask) {
        withAnimation(.snappy) {
            task.update(isCompleted: !task.isCompleted)
        }
        todoLists.first { $0.id == task.listID }?.updatedAt = .now
        PersistenceErrorReporter.save(modelContext, operation: "To-do aktualisieren")
    }

    // MARK: Zeile

    /// Abhak-Zeile für Gewohnheiten und Aufgaben, ganze Zeile tippbar.
    private func agendaRow(
        title: String,
        detail: String?,
        isDone: Bool,
        isWarning: Bool,
        symbol: (name: String, color: Color)? = nil,
        health: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: VitaSpacing.medium) {
                VitaCheckmark(isOn: isDone, offStyle: AnyShapeStyle(Color.secondary.opacity(0.6)))
                    .font(.title3)
                    .accessibilityHidden(true)
                // Symbol und Farbe der Gewohnheit; bei sehr großer Schrift weg,
                // damit der Name Platz behält.
                if let symbol, !dynamicTypeSize.isAccessibilitySize {
                    VitaSymbolBadge(systemImage: symbol.name, color: symbol.color.vitaReadable, size: 30)
                }
                // Bei sehr großer Schrift steht das Detail unter dem Titel,
                // sonst würden beide Spalten Wörter mitten im Wort trennen.
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(spacing: VitaSpacing.medium))
                layout {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .strikethrough(isDone)
                            .foregroundStyle(isDone ? .secondary : .primary)
                        // Health-Automatik: kleines Herz und Fortschritt.
                        if let health {
                            Label {
                                Text(health)
                            } icon: {
                                Image(systemName: "heart.fill")
                                    .foregroundStyle(VitaPalette.health.vitaReadable)
                            }
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let detail {
                        Text(detail)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(isWarning ? Color.red.vitaReadable : .secondary)
                            .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                    }
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(
            [isDone ? "Erledigt" : "Offen", detail, health.map { "Apple Health: \($0)" }]
                .compactMap(\.self)
                .joined(separator: ", ")
        )
        .accessibilityAddTraits(.isButton)
    }
}
