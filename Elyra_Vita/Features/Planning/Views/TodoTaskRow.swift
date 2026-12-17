import SwiftUI

// MARK: - TodoTaskRow

/// Eine Aufgabe als Listenzeile: Kreis hakt ab, Tipp auf den Text öffnet das
/// Bearbeiten, Fälligkeit rechts (bei wenig Platz darunter).
struct TodoTaskRow: View {
    @Environment(\.elyraAccentColor) private var accentColor

    let task: TodoTask
    /// Notiz und Priorität; nur in der Liste selbst, nicht auf der Planungsseite.
    var showsDetails = false
    /// Gesetzt bei Aufgaben mit Punkten: Abhaken läuft über den Server.
    var chore: ChoreRowState?
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    /// Eigenen Haken zurücknehmen (nur bei Aufgaben mit Punkten).
    var onUndo: (() -> Void)?
    /// Verlauf der Aufgabe (nur bei Aufgaben mit Punkten).
    var onHistory: (() -> Void)?
    /// Die fällige Runde auslassen (nur wenn das gerade geht).
    var onSkip: (() -> Void)?

    private var isDone: Bool {
        guard let chore else { return task.isCompleted }
        return chore.isDoneForCurrentDue || chore.doneToday != nil
    }

    /// Liegen gebliebene Aufgaben mit Punkten stehen rot da, bis jemand sie erledigt.
    private var titleStyle: AnyShapeStyle {
        if isDone { return AnyShapeStyle(.secondary) }
        if chore?.isOverdue == true { return AnyShapeStyle(Color.red.vitaReadable) }
        return AnyShapeStyle(.primary)
    }

    var body: some View {
        HStack(spacing: VitaSpacing.medium) {
            checkButton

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

            if showsDetails, chore == nil {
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
        .swipeActions(edge: .leading) {
            if let onSkip {
                Button("Auslassen", systemImage: "forward.end", action: onSkip)
                    .tint(.gray)
            }
            if let onHistory {
                Button("Verlauf", systemImage: "clock.arrow.circlepath", action: onHistory)
                    .tint(.indigo)
            }
        }
        .contextMenu {
            Button("Bearbeiten", systemImage: "pencil", action: onEdit)
            if let chore {
                if !chore.isDoneForCurrentDue, chore.doneToday == nil {
                    Button("Erledigt", systemImage: "checkmark", action: onToggle)
                }
                if let onSkip {
                    Button("Runde auslassen", systemImage: "forward.end", action: onSkip)
                }
                if chore.undoable != nil, let onUndo {
                    Button("Haken zurücknehmen", systemImage: "arrow.uturn.backward", action: onUndo)
                }
                if let onHistory {
                    Button("Verlauf", systemImage: "clock.arrow.circlepath", action: onHistory)
                }
            } else {
                Button(
                    task.isCompleted ? "Als offen markieren" : "Als erledigt markieren",
                    systemImage: task.isCompleted ? "arrow.uturn.backward" : "checkmark",
                    action: onToggle
                )
            }
            Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
        }
    }

    @ViewBuilder
    private var checkButton: some View {
        if chore?.isWorking == true {
            ProgressView()
                .frame(minWidth: 32, minHeight: 32)
                .accessibilityLabel("\(task.title) wird abgehakt")
        } else {
            VitaCheckButton(
                isOn: isDone,
                label: task.title,
                value: chore.map { chore in
                    if let today = chore.doneToday {
                        let time = ChoreFormat.time(today.createdAt)
                        return "heute um \(time) erledigt, plus \(ChoreFormat.points(today.points))"
                    }
                    let state = chore.isDoneForCurrentDue ? "erledigt" : "offen, \(ChoreFormat.points(task.points))"
                    return chore.count.map { "\(state), \($0.text)" } ?? state
                },
                action: onToggle
            )
            .font(.title3)
            .accessibilityHint(chore?.canUndoDoneToday == true ? "Bietet das Zurücknehmen an" : "")
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(task.title)
                .strikethrough(chore == nil && task.isCompleted)
                .foregroundStyle(titleStyle)
                .fixedSize(horizontal: false, vertical: true)
            if let chore {
                choreDetails(chore)
            } else if showsDetails, !task.note.isEmpty {
                Text(task.note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    /// Plan und Punkte, darunter wer zuletzt abgehakt hat.
    @ViewBuilder
    private func choreDetails(_ chore: ChoreRowState) -> some View {
        if let today = chore.doneToday {
            // Erledigt heute: wer, wann, wie viele Punkte. Mehr braucht es nicht.
            let name = chore.doneTodayName ?? "Mitglied"
            let time = ChoreFormat.time(today.createdAt)
            Text("\(name) · \(time) · \(Text("+\(today.points)").foregroundStyle(accentColor))")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
        } else if showsDetails || chore.last == nil {
            let icon = chore.isOnce ? "1.circle" : "arrow.trianglehead.2.clockwise"
            Text("\(Image(systemName: icon)) \(ChoreFormat.schedule(of: task)) · \(ChoreFormat.points(task.points))")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .accessibilityLabel("\(ChoreFormat.schedule(of: task, wide: true)), \(ChoreFormat.points(task.points))")
        }
        if chore.doneToday == nil, let last = chore.last, let name = chore.lastName {
            // Im Satz: „von dir“ und „Zuletzt du“ statt „Du“.
            Text(chore.isDoneForCurrentDue
                ? "Erledigt von \(name == "Du" ? "dir" : name) · +\(last.points)"
                : "Zuletzt \(name == "Du" ? "du" : name), \(ChoreFormat.moment(last.createdAt)) · +\(last.points)")
                .font(.caption)
                .foregroundStyle(chore.isDoneForCurrentDue ? accentColor : Color.secondary)
                .lineLimit(2)
        }
    }

    @ViewBuilder
    private var dueText: some View {
        if chore?.doneToday != nil {
            EmptyView()
        } else if chore?.isOnDemand == true {
            // Bei Bedarf gibt es keine Fälligkeit.
            EmptyView()
        } else if let count = chore?.count {
            countLabel(count)
        } else if let chore {
            // Einmalig: das Datum der Aufgabe (ohne Datum nichts), sonst die nächste Runde.
            if !chore.isDoneForCurrentDue, let due = task.choreDueDate {
                dueLabel(TodoDue.label(for: due))
            }
        } else if let due = task.dueDate, !task.isCompleted {
            dueLabel(TodoDue.label(for: due))
        }
    }

    /// „1 von 2 diese Woche“: hervorgehoben, wenn es knapp wird.
    private func countLabel(_ count: ChoreCount) -> some View {
        Text(count.text)
            .font(.caption.weight(count.isTight ? .semibold : .regular))
            .foregroundStyle(count.isTight ? accentColor : Color.secondary)
            .monospacedDigit()
            // Bei sehr großer Schrift umbrechen statt „diesen Mo…“.
            .lineLimit(2)
            .accessibilityLabel(count.isTight ? "\(count.text), wird knapp" : count.text)
    }

    private func dueLabel(_ label: TodoDue.Label) -> some View {
        Text(label.text)
            .font(.caption.weight(label.urgency == .upcoming ? .regular : .semibold))
            .foregroundStyle(
                label.urgency == .overdue ? Color.red.vitaReadable
                    : label.urgency == .today ? accentColor : Color.secondary
            )
            .lineLimit(1)
            .accessibilityLabel(label.accessibilityText)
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
