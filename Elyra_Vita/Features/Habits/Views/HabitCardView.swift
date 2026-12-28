import SwiftUI

/// Eine Gewohnheit als Listenzeile: Symbolkachel, Name, Serie und Uhrzeit,
/// bei Wochen- und Monatszielen der Stand im Zeitraum, rechts der Haken.
struct HabitCardView: View {
    let habit: Habit
    let selectedDate: Date
    let completionDays: [Date]
    let isCompleted: Bool
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    /// Beendet eine laufende Pause; nur im Kontextmenü pausierter Gewohnheiten.
    var onEndPause: (() -> Void)?
    /// Eigener VoiceOver-Name des Hakens, wenn die Zeile für einen anderen Tag steht.
    var checkLabel: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.editMode) private var editMode

    private var isDue: Bool {
        habit.isDue(on: selectedDate, completionDays: completionDays)
    }

    private var streak: Int {
        habit.currentStreak(on: selectedDate, completionDays: completionDays)
    }

    private var period: HabitProgress.Period? {
        HabitProgress.period(for: habit, on: selectedDate, completionDays: completionDays)
    }

    /// „Pausiert bis 16. Jan.“ oder „Pausiert“; nil, wenn heute keine Pause läuft.
    private var pauseText: String? {
        habit.pauseText(on: selectedDate)
    }

    private var isPaused: Bool {
        pauseText != nil
    }

    private var isLargeText: Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    /// Heute nichts mehr zu tun, ohne heute abgehakt zu sein (Ziel erreicht, freier Tag).
    /// Eine Pause zählt nicht dazu: Abhaken bleibt an Pausentagen möglich.
    private var isResting: Bool {
        !isDue && !isCompleted && !isPaused
    }

    private var toggleButton: some View {
        VitaCheckButton(
            isOn: isCompleted,
            label: checkLabel ?? "\(habit.name) abhaken",
            value: isCompleted ? "erledigt" : (isDue ? "offen" : (pauseText ?? restingText)),
            offStyle: isDue || isPaused ? AnyShapeStyle(Color.secondary.opacity(0.6)) : AnyShapeStyle(.quaternary),
            size: 44,
            action: onToggle
        )
        .font(.title)
        // Ein erledigter Haken bleibt bedienbar, sonst lässt sich ein Versehen am selben Tag nicht zurücknehmen.
        .disabled(isResting)
    }

    private var restingText: String {
        switch habit.recurrence {
        case .weekly: "Wochenziel erreicht"
        case .monthly: "Monatsziel erreicht"
        case .daily, .selectedDays, .monthDay: "Heute frei"
        }
    }

    private var title: some View {
        Text(habit.name)
            .font(.body.weight(.medium))
            .foregroundStyle(isCompleted || isResting || isPaused ? .secondary : .primary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Serie, Uhrzeit und Wiederholung; bei sehr großer Schrift untereinander.
    private var info: some View {
        let layout = isLargeText
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            if streak > 0 {
                // In der Pause gedämpft: Die Serie ruht, sie geht nicht verloren.
                Label("\(streak)", systemImage: "flame.fill")
                    .foregroundStyle(isPaused ? AnyShapeStyle(.secondary) : AnyShapeStyle(VitaPalette.streak.vitaReadable))
                    .accessibilityLabel(isPaused ? "Serie: \(streak) in Folge, ruht" : "Serie: \(streak) in Folge")
            }
            if let pauseText {
                Label(pauseText, systemImage: "pause.circle.fill")
                    .accessibilityIdentifier("habit.card.paused")
            }
            if habit.hasPerDayTimes {
                // Tage mit eigener Uhrzeit: „Mo–Do 15:00 · Fr 13:00“.
                Label(habit.weekdayScheduleText, systemImage: "bell.fill")
                    .accessibilityLabel("Erinnerung \(habit.weekdayScheduleText)")
            } else {
                Label(habit.hasReminder ? habit.reminderTimeText : "Ohne Erinnerung",
                      systemImage: habit.hasReminder ? "bell.fill" : "bell.slash")
                    .accessibilityLabel(habit.hasReminder ? "Erinnerung um \(habit.reminderTimeText)" : "Ohne Erinnerung")
                if habit.recurrence == .selectedDays {
                    Text(Habit.weekdayRangeText(habit.selectedWeekdays))
                } else if habit.recurrence == .monthDay {
                    Text(habit.monthDayText)
                }
            }
            if isResting {
                Text(restingText)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .labelStyle(CompactLabelStyle())
    }

    /// Stand eines Wochen- oder Monatsziels als Segmente.
    @ViewBuilder
    private var periodProgress: some View {
        if let period {
            VStack(alignment: .leading, spacing: 3) {
                if period.target <= 14 {
                    HStack(spacing: 3) {
                        ForEach(0 ..< period.target, id: \.self) { index in
                            Capsule()
                                .fill(index < period.done ? VitaPalette.habits.vitaSymbolFill : Color.secondary.opacity(0.2))
                                .frame(height: 5)
                        }
                    }
                    .frame(maxWidth: 220)
                    .animation(.smooth, value: period.done)
                } else {
                    SwiftUI.ProgressView(value: Double(min(period.done, period.target)), total: Double(period.target))
                        .tint(VitaPalette.habits.vitaSymbolFill)
                        .frame(maxWidth: 220)
                }
                Text(period.text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(period.text)
        }
    }

    /// Health-Automatik: Herz, Kennzahl und Stand von heute, sonst das Ziel.
    @ViewBuilder
    private var healthProgress: some View {
        if habit.hasHealthAutomation, let metric = habit.autoMetric {
            let service = HabitAutoCheckService.shared
            let value = service.value(for: metric, on: selectedDate)
            let autoChecked = isCompleted && habit.isAutoChecked(on: selectedDate)
            let text = value.map { metric.progressText(value: $0, target: habit.autoTarget) }
                ?? "Ziel: \(metric.targetText(habit.autoTarget))"
            VStack(alignment: .leading, spacing: 3) {
                if let value, !isCompleted {
                    SwiftUI.ProgressView(value: min(value, habit.autoTarget), total: max(habit.autoTarget, 1))
                        .tint(VitaPalette.health.vitaSymbolFill)
                        .frame(maxWidth: 220)
                }
                Label {
                    Text(autoChecked ? "Automatisch abgehakt · \(text)" : text)
                } icon: {
                    Image(systemName: "heart.fill")
                        .foregroundStyle(VitaPalette.health.vitaReadable)
                }
                .labelStyle(CompactLabelStyle())
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                autoChecked
                    ? "Automatisch abgehakt aus Apple Health, \(text)"
                    : "Apple Health, \(metric.title): \(text)"
            )
        }
    }

    var body: some View {
        HStack(alignment: isLargeText ? .top : .center, spacing: VitaSpacing.medium) {
            if !isLargeText {
                VitaIconTile(systemImage: habit.displaySymbol, color: habit.displayColor, size: 36)
                    .opacity(isResting || (isPaused && !isCompleted) ? 0.5 : 1)
            }
            VStack(alignment: .leading, spacing: 4) {
                title
                info
                periodProgress
                healthProgress
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if editMode?.wrappedValue.isEditing != true {
                toggleButton
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture(perform: onEdit)
        .swipeActions {
            // Ohne Rolle: Sie nähme die Zeile schon vor der Rückfrage heraus, und die Liste stürzt ab.
            Button("Löschen", systemImage: "trash", action: onDelete)
                .tint(.red)
            Button("Bearbeiten", systemImage: "pencil", action: onEdit).tint(.blue)
        }
        .contextMenu {
            Button("Bearbeiten", systemImage: "pencil", action: onEdit)
            if isPaused, let onEndPause {
                Button("Pause beenden", systemImage: "play.circle", action: onEndPause)
            }
            Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
        }
    }
}

/// Symbol und Text eng beieinander („🔥 12“), wie in der Zeile des Prototyps.
private struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon
            configuration.title
        }
    }
}
