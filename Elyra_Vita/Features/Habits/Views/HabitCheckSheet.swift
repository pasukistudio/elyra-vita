import PasukiUI
import SwiftData
import SwiftUI

// MARK: - HabitCheckSheet

/// Blatt aus „Erfassen“: die am Tag fälligen Gewohnheiten zum Abhaken, wie
/// die Karte auf Heute. Unten geht es zur Gewohnheiten-Seite.
struct HabitCheckSheet: View {
    let selectedDate: Date
    /// Öffnet Planen › Gewohnheiten; `true` legt dort gleich eine neue an.
    let onOpenHabits: (_ createNew: Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @Query(sort: \Habit.createdAt) private var habits: [Habit]
    @Query private var completions: [HabitCompletion]

    var body: some View {
        NavigationStack {
            content
                .appBackground()
                .navigationTitle(BookingDayTitle.title("Gewohnheiten", for: selectedDate))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Fertig") { dismiss() }
                            .accessibilityIdentifier("habitCheck.done")
                    }
                }
        }
    }

    // MARK: - Inhalt

    private var activeHabits: [Habit] { habits.filter { !$0.isArchived } }

    @ViewBuilder
    private var content: some View {
        let due = TodayAgenda.dueHabits(habits, completions: completions, on: selectedDate)
        if activeHabits.isEmpty {
            VitaEmptyState(
                title: "Noch keine Gewohnheit",
                systemImage: "checkmark.seal",
                message: "Lege eine Gewohnheit an, dann kannst du sie hier schnell abhaken.",
                tint: VitaPalette.habits
            ) {
                Button("Gewohnheit anlegen") { onOpenHabits(true) }
                    .buttonStyle(.vitaProminent)
                    .accessibilityIdentifier("habitCheck.create")
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: VitaSpacing.cards) {
                    if due.isEmpty {
                        Label(nothingDueText, systemImage: "checkmark.circle")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .vitaCard()
                    } else {
                        dueCard(due)
                    }
                    Button { onOpenHabits(false) } label: {
                        Label("Alle Gewohnheiten", systemImage: "list.bullet")
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("habitCheck.openAll")
                }
                .padding(VitaSpacing.page)
            }
            .scrollIndicators(.hidden)
        }
    }

    private var nothingDueText: String {
        Calendar.current.isDateInToday(selectedDate) ? "Heute ist nichts fällig." : "An diesem Tag ist nichts fällig."
    }

    private func dueCard(_ due: [Habit]) -> some View {
        let counted = TodayAgenda.progressHabits(habits, completions: completions, on: selectedDate)
        return VStack(alignment: .leading, spacing: VitaSpacing.xxSmall) {
            VitaSectionHeader(
                title: "Fällig",
                detail: "\(counted.filter(isDone).count) von \(counted.count) erledigt",
                systemImage: "checkmark.seal.fill",
                color: VitaPalette.habits
            )
            .padding(.bottom, VitaSpacing.xSmall)
            ForEach(due) { habit in
                row(habit)
            }
        }
        .vitaCard()
    }

    private func row(_ habit: Habit) -> some View {
        let done = isDone(habit)
        let time = habit.reminderTimeOrNil(on: selectedDate)
        return Button {
            HabitDayToggle.toggle(habit, on: selectedDate, completions: completions, in: modelContext)
        } label: {
            HStack(spacing: VitaSpacing.medium) {
                VitaCheckmark(isOn: done, offStyle: AnyShapeStyle(Color.secondary.opacity(0.6)))
                    .font(.title3)
                    .accessibilityHidden(true)
                if !dynamicTypeSize.isAccessibilitySize {
                    VitaSymbolBadge(systemImage: habit.displaySymbol, color: habit.displayColor.vitaReadable, size: 30)
                }
                Text(habit.name)
                    .strikethrough(done)
                    .foregroundStyle(done ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let time {
                    Text(time)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(habit.name)
        .accessibilityValue([done ? "Erledigt" : "Offen", time].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("habitCheck.row")
    }

    private func isDone(_ habit: Habit) -> Bool {
        HabitDayToggle.isDone(habit, on: selectedDate, completions: completions)
    }
}

#Preview("Gewohnheiten abhaken") {
    HabitCheckSheet(selectedDate: .now) { _ in }
        .modelContainer(for: [Habit.self, HabitCompletion.self], inMemory: true)
}
