import SwiftUI

// MARK: - TodoTaskRow

/// Eine Aufgabe als Listenzeile: Ein Tipp hakt ab, rechts stehen die Punkte.
/// Darunter, ob sie wartet, wie oft sie dran ist und wer sie zuletzt gemacht hat.
struct TodoTaskRow: View {
    let task: TodoTask
    /// Gesetzt bei Aufgaben mit Punkten: Abhaken läuft über den Server.
    var chore: ChoreRowState?
    /// Ein Tipp öffnet das Bearbeiten statt abzuhaken.
    var isEditing = false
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

    var body: some View {
        let status = TodoTaskStatus(task: task, chore: chore)
        VitaCheckRow(
            title: task.title,
            systemImage: task.displaySymbol,
            tone: .tasks,
            symbolColor: task.displayColor,
            isDone: isDone,
            isWorking: chore?.isWorking == true,
            spokenDetails: spokenDetails(status),
            hint: chore?.canUndoDoneToday == true ? "Bietet das Zurücknehmen an" : "",
            onEdit: isEditing ? onEdit : nil,
            onToggle: onToggle
        ) {
            details(status)
        } trailing: {
            if let chore { ChorePointsLabel(task: task, chore: chore) } else { priority }
        }
        .swipeActions(allowsFullSwipe: false) {
            // Ohne Rolle: Sie nähme die Zeile schon vor der Rückfrage heraus, und die Liste stürzt ab.
            Button("Löschen", systemImage: "trash", action: onDelete)
                .tint(.red)
            Button("Bearbeiten", systemImage: "pencil", action: onEdit)
                .tint(Color(light: 0x56646A, dark: 0x56646A))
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
        .contextMenu { menu }
    }

    // MARK: Text unter dem Namen

    @ViewBuilder
    private func details(_ status: TodoTaskStatus) -> some View {
        if let text = status.text {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if status.isWaiting {
                    Image(systemName: "clock.fill").font(.footnote)
                }
                Text(text)
                    .font(.subheadline.weight(status.isWaiting ? .semibold : .regular))
                    .monospacedDigit()
            }
            .foregroundStyle(status.isWaiting ? VitaTone.amber.text : VitaPalette.quietText)
        }
        if let last = status.last {
            Text(last)
                .font(.footnote)
                .foregroundStyle(VitaPalette.quietText)
                .lineLimit(2)
        }
        if chore == nil, !task.note.isEmpty {
            Text(task.note)
                .font(.footnote)
                .foregroundStyle(VitaPalette.quietText)
                .lineLimit(1)
        }
    }

    private func spokenDetails(_ status: TodoTaskStatus) -> String {
        var parts = [status.spoken, status.last]
        if let chore {
            parts.append(ChorePointsLabel.spoken(task, chore: chore))
        } else {
            parts.append(task.note.isEmpty ? nil : task.note)
            if !task.isCompleted {
                parts.append(task.priority == 2 ? "hohe Priorität" : task.priority == 0 ? "niedrige Priorität" : nil)
            }
        }
        return parts.compactMap { $0 }.joined(separator: ", ")
    }

    // MARK: Rechts

    @ViewBuilder
    private var priority: some View {
        if !task.isCompleted {
            switch task.priority {
            case 2: Image(systemName: "exclamationmark.2").foregroundStyle(VitaTone.coral.text)
            case 0: Image(systemName: "arrow.down").foregroundStyle(VitaPalette.quietText)
            default: EmptyView()
            }
        }
    }

    // MARK: Langes Drücken

    @ViewBuilder
    private var menu: some View {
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

// MARK: - ChorePointsLabel

/// Die Punkte rechts in der Zeile, nach dem Abhaken mit Plus. Auch auf Heute.
struct ChorePointsLabel: View {
    let task: TodoTask
    let chore: ChoreRowState
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let points = chore.doneToday?.points ?? task.points
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                Text((chore.doneToday == nil ? "" : "+") + ChoreFormat.points(points))
                    .font(.subheadline.bold())
            } else {
                VStack(spacing: 0) {
                    Text(chore.doneToday == nil ? "\(points)" : "+\(points)")
                        .font(.title3.bold())
                    Text(points == 1 ? "Punkt" : "Punkte")
                        .font(.caption2.weight(.medium))
                }
                .fixedSize()
            }
        }
        .monospacedDigit()
        .foregroundStyle(VitaTone.tasks.text)
    }

    /// Für VoiceOver: „3 Punkte“, abgehakt „plus 3 Punkte“.
    static func spoken(_ task: TodoTask, chore: ChoreRowState) -> String {
        let points = ChoreFormat.points(chore.doneToday?.points ?? task.points)
        return chore.doneToday == nil ? points : "plus \(points)"
    }
}

// MARK: - TodoTaskStatus

/// Die Texte unter dem Namen einer Aufgabe, getrennt von der Ansicht und
/// damit prüfbar.
struct TodoTaskStatus: Equatable {
    /// „Seit gestern dran“, „1 von 2 diese Woche“, „Morgen, alle 3 Tage“ …
    var text: String?
    /// Dasselbe ausgeschrieben für VoiceOver.
    var spoken: String?
    /// Liegen geblieben oder knapp: bernstein mit Uhr.
    var isWaiting = false
    /// „Zuletzt Anna, gestern 18:30“.
    var last: String?

    @MainActor
    init(task: TodoTask, chore: ChoreRowState?, now: Date = .now, calendar: Calendar = .current) {
        guard let chore else {
            if !task.isCompleted, let due = task.dueDate { setDue(due, now: now, calendar: calendar) }
            return
        }
        if let today = chore.doneToday {
            // Erledigt heute: wer und wann, die Punkte stehen rechts.
            text = "\(chore.doneTodayName ?? "Mitglied"), \(ChoreFormat.time(today.createdAt, calendar: calendar))"
            spoken = text
            return
        }
        let plan = ChoreFormat.schedule(of: task)
        let spokenPlan = ChoreFormat.schedule(of: task, wide: true)
        if let count = chore.count {
            isWaiting = count.isTight
            text = count.isTight ? "\(count.text), wird knapp" : count.text
            spoken = text
        } else if !chore.isDoneForCurrentDue, let due = task.choreDueDate {
            setDue(due, now: now, calendar: calendar)
            // Einmalig sagt schon das Datum.
            if !isWaiting, !chore.isOnce {
                text = [text, plan].compactMap { $0 }.joined(separator: ", ")
                spoken = [spoken, spokenPlan].compactMap { $0 }.joined(separator: ", ")
            }
        } else {
            text = plan
            spoken = spokenPlan
        }
        if let completion = chore.last, let name = chore.lastName {
            // Im Satz: „von dir“ und „Zuletzt du“ statt „Du“.
            last = chore.isDoneForCurrentDue
                ? "Erledigt von \(name == "Du" ? "dir" : name)"
                : "Zuletzt \(name == "Du" ? "du" : name), \(ChoreFormat.moment(completion.createdAt, now: now, calendar: calendar))"
        }
    }

    /// Heute braucht keinen Hinweis: Die Aufgabe steht schon unter „Heute“.
    private mutating func setDue(_ due: Date, now: Date, calendar: Calendar) {
        let label = TodoDue.label(for: due, now: now, calendar: calendar)
        guard label.urgency != .today else { return }
        isWaiting = label.urgency == .overdue
        let day = ChoreFormat.day(due, now: now, calendar: calendar)
        text = isWaiting ? "Seit \(day) dran" : day.prefix(1).uppercased() + day.dropFirst()
        spoken = label.accessibilityText
    }
}
