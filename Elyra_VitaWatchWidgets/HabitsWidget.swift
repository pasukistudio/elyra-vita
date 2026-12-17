import SwiftUI
import WidgetKit

/// Was bei den Gewohnheiten jetzt dran ist (fällig oder in den nächsten 30
/// Minuten), sonst ruhig die nächste mit Uhrzeit. Antippen öffnet die Liste.
struct HabitsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "de.pasukistudio.elyra-vita.habits", provider: SnapshotProvider(ranksHabits: true)) { entry in
            HabitsWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Gewohnheiten")
        .description("Zeigt, was jetzt dran ist, und sonst die nächste Gewohnheit.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct HabitsWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        HabitsWidgetView(
            glance: HabitGlance(habits: entry.snapshot.habits(on: entry.date), at: entry.date),
            family: family
        )
        .widgetURL(WatchRoute.habits.url)
        .containerBackground(.clear, for: .widget)
    }
}

struct HabitsWidgetView: View {
    let glance: HabitGlance
    let family: WidgetFamily

    /// Kurzfassung für Zeile, Ecke und VoiceOver.
    private var summary: String {
        switch glance.state {
        case .notLoaded: return "Nicht geladen"
        case .nothingDue: return "Nichts fällig"
        case .allDone: return "Alles erledigt"
        case let .now(items):
            let first = items.first?.name ?? ""
            return items.count > 1 ? "Jetzt: \(first) +\(items.count - 1)" : "Jetzt: \(first)"
        case let .next(_, minute):
            return "Nächste \(HabitAgenda.clockText(minutes: minute))"
        }
    }

    private var progressText: String {
        "\(glance.done) von \(glance.total) erledigt"
    }

    var body: some View {
        switch family {
        case .accessoryInline:
            inline
        case .accessoryRectangular:
            rectangular
        case .accessoryCorner:
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(VitaPalette.habits)
                .widgetAccentable()
                .widgetLabel {
                    Text(summary).privacySensitive()
                }
                .accessibilityLabel("Gewohnheiten: \(summary)")
        default:
            circular
        }
    }

    @ViewBuilder
    private var inline: some View {
        if case let .next(item, minute) = glance.state {
            Label {
                Text("Nächste \(HabitAgenda.clockText(minutes: minute)) \(item.name)").privacySensitive()
            } icon: {
                Image(systemName: "checkmark.circle")
            }
        } else if case .now = glance.state {
            Label {
                Text(summary).privacySensitive()
            } icon: {
                Image(systemName: "checkmark.circle")
            }
        } else {
            Label("Gewohnheiten: \(summary)", systemImage: "checkmark.circle")
        }
    }

    // MARK: Rund: Ring = Tagesfortschritt, Mitte = jetzt dran

    private var circular: some View {
        Gauge(value: glance.fraction) {
            Image(systemName: "checkmark")
        } currentValueLabel: {
            circularCenter
        }
        .gaugeStyle(.accessoryCircular)
        .tint(VitaPalette.habits)
        .accessibilityLabel("Gewohnheiten: \(summary), \(progressText)")
    }

    @ViewBuilder
    private var circularCenter: some View {
        switch glance.state {
        case .notLoaded:
            Text("–")
        case .allDone, .nothingDue:
            Image(systemName: "checkmark")
                .widgetAccentable()
        case .now:
            Text("\(glance.nowCount)")
                .widgetAccentable()
                .minimumScaleFactor(0.5)
        case .next:
            // Nichts dran: ohne Akzent.
            Text("0")
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Rechteckig

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            Label(rectangularTitle, systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(VitaPalette.habits)
                .widgetAccentable()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            rectangularLines
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var rectangularTitle: String {
        switch glance.state {
        case .notLoaded: return "Gewohnheiten"
        case .nothingDue: return "Nichts fällig"
        case .allDone: return "Alles erledigt"
        case let .now(items): return "Jetzt dran · \(items.count)"
        case let .next(_, minute): return "Nächste \(HabitAgenda.clockText(minutes: minute))"
        }
    }

    @ViewBuilder
    private var rectangularLines: some View {
        switch glance.state {
        case .notLoaded:
            Text("Am iPhone öffnen")
                .foregroundStyle(.secondary)
        case .nothingDue:
            Text("Heute frei")
                .foregroundStyle(.secondary)
        case .allDone:
            Text(progressText)
                .foregroundStyle(.secondary)
        case let .now(items):
            nameLine(items[0])
            if items.count == 2 {
                nameLine(items[1])
            } else if items.count > 2 {
                Text("+ \(items.count - 1) weitere")
                    .foregroundStyle(.secondary)
            }
        case let .next(item, _):
            Text(item.name)
                .lineLimit(1)
                // Auf gesperrtem oder gedimmtem Zifferblatt ausblendbar.
                .privacySensitive()
            Text(progressText)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    /// „08:00 Vitamine“; ohne Uhrzeit nur der Name.
    private func nameLine(_ item: WatchWidgetSnapshot.Habit) -> some View {
        HStack(spacing: 4) {
            if let minutes = item.minutes {
                Text(HabitAgenda.clockText(minutes: minutes))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Text(item.name)
                .privacySensitive()
        }
        .lineLimit(1)
    }
}

#Preview("Jetzt dran", as: .accessoryRectangular) {
    HabitsWidget()
} timeline: {
    SnapshotEntry(date: SnapshotProvider.previewMorning, snapshot: SnapshotProvider.sample)
    SnapshotEntry(date: SnapshotProvider.previewAfternoon, snapshot: SnapshotProvider.sample)
}

#Preview("Rund", as: .accessoryCircular) {
    HabitsWidget()
} timeline: {
    SnapshotEntry(date: SnapshotProvider.previewMorning, snapshot: SnapshotProvider.sample)
    SnapshotEntry(date: SnapshotProvider.previewAfternoon, snapshot: SnapshotProvider.sample)
}
