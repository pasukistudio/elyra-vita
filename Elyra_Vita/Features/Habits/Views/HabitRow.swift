import SwiftUI

// MARK: - HabitRow

/// Eine Gewohnheit als Listenzeile: Ein Tipp hakt für heute ab. Darunter die
/// Serie oder der Stand des Ziels, bei Bedarf „Gestern nachholen“ oder
/// „Pause beenden“. Nach erreichtem Ziel zählt ein weiterer Tag dazu. Was heute
/// nicht dran ist, öffnet stattdessen das Blatt.
struct HabitRow: View {
    let habit: Habit
    let today: Date
    /// Erledigte Tage, je als Tagesbeginn.
    let days: [Date]
    let isDone: Bool
    let yesterday: Yesterday
    var isEditing = false
    let onToggle: () -> Void
    let onYesterday: () -> Void
    let onEndPause: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    enum Yesterday {
        /// Gestern nicht dran oder erledigt.
        case settled
        case missed
        /// Eben nachgeholt; ein Tipp nimmt es zurück.
        case caughtUp
    }

    /// Mehr Punkte passen nicht neben den Namen.
    private static let dotLimit = 4

    private var isPaused: Bool {
        habit.isPaused(on: today)
    }

    private var isResting: Bool {
        HabitProgress.isResting(habit, on: today, days: days)
    }

    private var period: HabitProgress.Period? {
        isPaused ? nil : HabitProgress.period(for: habit, on: today, completionDays: days)
    }

    var body: some View {
        let status = HabitStatus(habit: habit, days: days, missedYesterday: yesterday == .missed, today: today)
        let health = healthStatus
        let isResting = isResting
        let isExtra = !isDone && period?.isReached == true
        VStack(alignment: .leading, spacing: 0) {
            VitaCheckRow(
                title: habit.name,
                systemImage: habit.displaySymbol,
                symbolColor: habit.displayColor,
                isDone: isDone,
                isResting: isResting && !isEditing,
                spokenDetails: [status.text, status.time.map { "Erinnerung um \($0)" }, health?.spoken]
                    .compactMap { $0 }.joined(separator: ", "),
                spokenState: isResting ? "heute nicht dran" : isExtra ? "heute noch nicht abgehakt" : nil,
                hint: isExtra ? "Zählt zusätzlich zum Ziel" : "",
                onEdit: isEditing || isResting ? onEdit : nil,
                onToggle: onToggle
            ) {
                details(status, health: health)
            } trailing: {
                dots
            }
            .accessibilityIdentifier("habits.row")
            if !isEditing { action }
        }
        .vitaRowActions(edit: onEdit, delete: onDelete)
    }

    // MARK: Text unter dem Namen

    @ViewBuilder
    private func details(_ status: HabitStatus, health: HealthStatus?) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                statusText(status).fixedSize()
                time(status)
            }
            VStack(alignment: .leading, spacing: 2) {
                statusText(status).fixedSize(horizontal: false, vertical: true)
                time(status)
            }
        }
        if let period, period.target > Self.dotLimit {
            VitaSegmentBar(segments: period.target, filled: Double(min(period.done, period.target)), tone: .habits)
                .frame(maxWidth: 220)
                .padding(.vertical, 3)
        }
        if let health {
            if let fraction = health.fraction {
                SwiftUI.ProgressView(value: fraction)
                    .tint(VitaPalette.health.vitaSymbolFill)
                    .frame(maxWidth: 220)
                    .padding(.vertical, 2)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: "heart.fill")
                    .foregroundStyle(VitaPalette.health.vitaReadable)
                Text(health.text)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.footnote)
            .foregroundStyle(VitaPalette.quietText)
        }
    }

    private func statusText(_ status: HabitStatus) -> some View {
        Text(status.text)
            .font(.subheadline)
            .monospacedDigit()
            .foregroundStyle(VitaPalette.quietText)
    }

    @ViewBuilder
    private func time(_ status: HabitStatus) -> some View {
        if let time = status.time {
            HStack(spacing: 3) {
                Image(systemName: "bell.fill").font(.caption2)
                Text(time).monospacedDigit().fixedSize()
            }
            .font(.footnote)
            .foregroundStyle(VitaPalette.quietText)
        }
    }

    /// Stand eines kleinen Ziels: Der große Kreis gilt für heute, die Punkte für den Zeitraum.
    @ViewBuilder
    private var dots: some View {
        if !isEditing, let period, period.target <= Self.dotLimit {
            HStack(spacing: 4) {
                ForEach(0 ..< period.target, id: \.self) { index in
                    let isFilled = index < period.done
                    Circle()
                        .fill(isFilled ? habit.displayColor.vitaSymbolFill : .clear)
                        .strokeBorder(isFilled ? .clear : VitaPalette.quietText, lineWidth: 1.5)
                        .frame(width: 11, height: 11)
                }
            }
        }
    }

    // MARK: Zweiter Weg unter der Zeile

    @ViewBuilder
    private var action: some View {
        switch yesterday {
        case .missed:
            // Bewusst nur Schrift: Der Hauptweg bleibt das Abhaken für heute.
            actionButton("Gestern nachholen", systemImage: "arrow.uturn.backward", action: onYesterday)
                .accessibilityLabel("\(habit.name) für gestern nachholen")
                .accessibilityIdentifier("habits.catchUp")
        case .caughtUp:
            actionButton("Gestern nachgeholt", systemImage: "checkmark", action: onYesterday)
                .accessibilityLabel("\(habit.name), gestern nachgeholt")
                .accessibilityHint("Nimmt den Haken für gestern zurück")
                .accessibilityIdentifier("habits.caughtUp")
        case .settled:
            EmptyView()
        }
        if isPaused {
            actionButton("Pause beenden", systemImage: "play.fill", action: onEndPause)
                .accessibilityLabel("Pause von \(habit.name) beenden")
                .accessibilityIdentifier("habits.resume")
        }
    }

    private func actionButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage).font(.footnote.weight(.semibold))
                Text(title)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(habit.displayColor.vitaReadable)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 0 : 44 + VitaSpacing.medium)
        .padding(.bottom, -6)
    }

    // MARK: Apple Health

    private struct HealthStatus {
        let text: String
        let spoken: String
        /// Balken, solange das Ziel offen und ein Wert da ist.
        var fraction: Double?
    }

    /// Stand der Health-Automatik von heute, sonst das Ziel.
    private var healthStatus: HealthStatus? {
        guard habit.hasHealthAutomation, let metric = habit.autoMetric else { return nil }
        let value = HabitAutoCheckService.shared.value(for: metric, on: today)
        let text = value.map { metric.progressText(value: $0, target: habit.autoTarget) }
            ?? "Ziel: \(metric.targetText(habit.autoTarget))"
        if isDone, habit.isAutoChecked(on: today) {
            return HealthStatus(
                text: "Automatisch abgehakt · \(text)", spoken: "Automatisch abgehakt aus Apple Health, \(text)"
            )
        }
        return HealthStatus(
            text: text,
            spoken: "Apple Health, \(metric.title): \(text)",
            fraction: isDone ? nil : value.map { min(max($0 / max(habit.autoTarget, 1), 0), 1) }
        )
    }
}
