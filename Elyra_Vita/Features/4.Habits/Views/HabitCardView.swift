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

    private var isDue: Bool {
        habit.isDue(on: selectedDate, completionDays: completionDays)
    }

    private var streak: Int {
        habit.currentStreak(on: selectedDate, completionDays: completionDays)
    }

    var body: some View {
        HStack(spacing: 14) {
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
            .disabled(!isDue)

            VStack(alignment: .leading, spacing: 7) {
                Text(habit.name)
                    .font(.headline)
                    .strikethrough(isCompleted)
                    .foregroundStyle(isCompleted ? .secondary : .primary)
                HStack(spacing: 6) {
                    Label(habit.recurrenceText, systemImage: "repeat")
                    Text("·")
                    Label(habit.reminderTimeText, systemImage: habit.hasReminder ? "bell" : "bell.slash")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            if streak > 0 {
                Label("\(streak)", systemImage: "flame.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(VitaPalette.streak)
                    .accessibilityLabel("\(streak) in Folge")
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
