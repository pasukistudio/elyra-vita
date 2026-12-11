import SwiftUI

struct HabitCardView: View {
    let habit: Habit
    let selectedDate: Date
    let completionDays: [Date]
    let isCompleted: Bool
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    @Environment(\.elyraAccentColor) private var accentColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var isDue: Bool {
        habit.isDue(on: selectedDate, completionDays: completionDays)
    }

    private var streak: Int {
        habit.currentStreak(on: selectedDate, completionDays: completionDays)
    }

    private var isLargeText: Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    private var toggleButton: some View {
        Button(action: onToggle) {
            Image(systemName: isCompleted ? "checkmark.circle.fill" : "circle")
                .vitaCheck(isOn: isCompleted)
                .font(.title)
                .foregroundStyle(
                    isCompleted
                        ? AnyShapeStyle(accentColor)
                        : (isDue ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
                )
        }
        .buttonStyle(.plain)
        // Ein erledigter Haken bleibt bedienbar, sonst lässt sich ein Versehen am selben Tag nicht zurücknehmen.
        .disabled(!isDue && !isCompleted)
    }

    private var title: some View {
        Text(habit.name)
            .font(.headline)
            .strikethrough(isCompleted)
            .foregroundStyle(isCompleted ? .secondary : .primary)
    }

    /// Wiederholung und Erinnerung; bei sehr großer Schrift untereinander.
    private var info: some View {
        let layout = isLargeText
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            Label(habit.recurrenceText, systemImage: "repeat")
            if !isLargeText {
                Text("·")
            }
            Label(habit.reminderTimeText, systemImage: habit.hasReminder ? "bell" : "bell.slash")
            if !isDue, !isCompleted, habit.recurrence == .weekly || habit.recurrence == .monthly {
                Text(habit.recurrence == .weekly ? "Wochenziel erreicht" : "Monatsziel erreicht")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var streakBadge: some View {
        if streak > 0 {
            Label("\(streak)", systemImage: "flame.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(VitaPalette.streak)
                .accessibilityLabel("\(streak) in Folge")
        }
    }

    var body: some View {
        Group {
            if isLargeText {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 14) {
                        toggleButton
                        title
                        Spacer(minLength: 0)
                    }
                    info
                    streakBadge
                }
            } else {
                HStack(spacing: 14) {
                    toggleButton
                    VStack(alignment: .leading, spacing: 7) {
                        title
                        info
                    }
                    Spacer(minLength: 0)
                    streakBadge
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture(perform: onEdit)
        .swipeActions {
            Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
            Button("Bearbeiten", systemImage: "pencil", action: onEdit).tint(.blue)
        }
        .contextMenu {
            Button("Bearbeiten", systemImage: "pencil", action: onEdit)
            Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
        }
    }
}
