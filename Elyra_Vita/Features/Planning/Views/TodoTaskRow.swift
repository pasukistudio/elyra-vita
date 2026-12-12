import SwiftUI

// MARK: - TodoTaskRow

/// Eine Aufgabe als Listenzeile: Kreis hakt ab, Tipp auf den Text öffnet das
/// Bearbeiten, Fälligkeit rechts (bei wenig Platz darunter).
struct TodoTaskRow: View {
    @Environment(\.elyraAccentColor) private var accentColor

    let task: TodoTask
    /// Notiz und Priorität; nur in der Liste selbst, nicht auf der Planungsseite.
    var showsDetails = false
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: VitaSpacing.medium) {
            VitaCheckButton(isOn: task.isCompleted, label: task.title, action: onToggle)
                .font(.title3)

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    title
                    Spacer(minLength: VitaSpacing.small)
                    dueText
                }
                VStack(alignment: .leading, spacing: 2) {
                    title
                    dueText
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if showsDetails {
                priorityIndicator
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onEdit)
        .swipeActions {
            Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
                .tint(.red)
            Button("Bearbeiten", systemImage: "pencil", action: onEdit)
                .tint(.blue)
        }
        .contextMenu {
            Button("Bearbeiten", systemImage: "pencil", action: onEdit)
            Button(
                task.isCompleted ? "Als offen markieren" : "Als erledigt markieren",
                systemImage: task.isCompleted ? "arrow.uturn.backward" : "checkmark",
                action: onToggle
            )
            Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(task.title)
                .strikethrough(task.isCompleted)
                .foregroundStyle(task.isCompleted ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
            if showsDetails, !task.note.isEmpty {
                Text(task.note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private var dueText: some View {
        if let due = task.dueDate, !task.isCompleted {
            let label = TodoDue.label(for: due)
            Text(label.text)
                .font(.caption.weight(label.urgency == .upcoming ? .regular : .semibold))
                .foregroundStyle(
                    label.urgency == .overdue ? Color.red.vitaReadable
                        : label.urgency == .today ? accentColor : Color.secondary
                )
                .lineLimit(1)
                .accessibilityLabel(label.accessibilityText)
        }
    }

    @ViewBuilder
    private var priorityIndicator: some View {
        switch task.priority {
        case 2:
            Image(systemName: "exclamationmark.2")
                .foregroundStyle(.red)
        case 0:
            Image(systemName: "arrow.down")
                .foregroundStyle(.secondary)
        default:
            EmptyView()
        }
    }
}
