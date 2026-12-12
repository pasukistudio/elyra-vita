import SwiftUI
import WidgetKit

/// Offene Gewohnheiten von heute. Antippen öffnet die Liste.
struct HabitsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "de.pasukistudio.elyra-vita.habits", provider: SnapshotProvider()) { entry in
            HabitsWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Gewohnheiten")
        .description("Zeigt, was heute noch offen ist.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct HabitsWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        HabitsWidgetView(habits: entry.snapshot.habits(on: entry.date), family: family)
            .widgetURL(WatchRoute.habits.url)
            .containerBackground(.clear, for: .widget)
    }
}

struct HabitsWidgetView: View {
    /// `nil`: für heute noch nicht geladen.
    let habits: WatchWidgetSnapshot.Habits?
    let family: WidgetFamily

    private var done: Int { habits?.doneCount ?? 0 }
    private var total: Int { habits?.items.count ?? 0 }
    private var fraction: Double { total > 0 ? Double(done) / Double(total) : 0 }

    /// „2 offen“, „Alles erledigt“, „Nichts fällig“ oder „Nicht geladen“.
    private var summary: String {
        guard habits != nil else { return "Nicht geladen" }
        if total == 0 { return "Nichts fällig" }
        return done == total ? "Alles erledigt" : "\(total - done) offen"
    }

    var body: some View {
        switch family {
        case .accessoryInline:
            Label("Gewohnheiten: \(summary)", systemImage: "checkmark.circle")
        case .accessoryRectangular:
            rectangular
        case .accessoryCorner:
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(VitaPalette.habits)
                .widgetAccentable()
                .widgetLabel(summary)
                .accessibilityLabel("Gewohnheiten: \(summary)")
        default:
            circular
        }
    }

    private var circular: some View {
        Gauge(value: fraction) {
            Image(systemName: "checkmark")
        } currentValueLabel: {
            Text(habits == nil ? "–" : "\(done)/\(total)")
                .minimumScaleFactor(0.5)
        }
        .gaugeStyle(.accessoryCircular)
        .tint(VitaPalette.habits)
        .accessibilityLabel("Gewohnheiten: \(summary)")
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            Label(summary, systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(VitaPalette.habits)
                .widgetAccentable()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if habits == nil {
                Text("Am iPhone öffnen")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array((habits?.openNames ?? []).prefix(2).enumerated()), id: \.offset) { _, name in
                    Text(name)
                        .lineLimit(1)
                        // Auf gesperrtem oder gedimmtem Zifferblatt ausblendbar.
                        .privacySensitive()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
