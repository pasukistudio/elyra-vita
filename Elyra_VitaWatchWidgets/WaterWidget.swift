import SwiftUI
import WidgetKit

/// Wasser heute. Antippen öffnet die Wassereingabe.
struct WaterWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "de.pasukistudio.elyra-vita.water", provider: SnapshotProvider()) { entry in
            WaterWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Wasser heute")
        .description("Zeigt die Trinkmenge. Antippen öffnet die Eingabe.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct WaterWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        WaterWidgetView(water: entry.snapshot.water(on: entry.date), family: family)
            .widgetURL(WatchRoute.water.url)
            .containerBackground(.clear, for: .widget)
    }
}

struct WaterWidgetView: View {
    /// `nil`: noch nichts vom iPhone geladen.
    let water: WatchWidgetSnapshot.Water?
    let family: WidgetFamily

    private var total: Int { water?.totalMilliliters ?? 0 }
    private var goal: Int? { water?.goalMilliliters.flatMap { $0 > 0 ? $0 : nil } }
    private var fraction: Double { goal.map { min(Double(total) / Double($0), 1) } ?? 0 }

    var body: some View {
        switch family {
        case .accessoryInline:
            Label(water == nil ? "Wasser: nicht geladen" : "\(number(total)) ml Wasser", systemImage: "drop.fill")
        case .accessoryRectangular:
            rectangular
        case .accessoryCorner:
            Image(systemName: "drop.fill")
                .font(.title2)
                .foregroundStyle(VitaPalette.water)
                .widgetAccentable()
                .widgetLabel(water == nil ? "Nicht geladen" : amountText)
                .accessibilityLabel(accessibilityText)
        default:
            circular
        }
    }

    private var circular: some View {
        Gauge(value: fraction) {
            Image(systemName: "drop.fill")
        } currentValueLabel: {
            Text(water == nil ? "–" : number(total))
                .minimumScaleFactor(0.5)
        }
        .gaugeStyle(.accessoryCircular)
        .tint(VitaPalette.water)
        .accessibilityLabel(accessibilityText)
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("Wasser heute", systemImage: "drop.fill")
                .font(.headline)
                .foregroundStyle(VitaPalette.water)
                .widgetAccentable()
            Text(water == nil ? "Noch nicht geladen" : amountText)
                .font(.body.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if goal != nil {
                ProgressView(value: fraction)
                    .tint(VitaPalette.water)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var amountText: String {
        goal.map { "\(number(total)) / \(number($0)) ml" } ?? "\(number(total)) ml"
    }

    private var accessibilityText: String {
        water == nil ? "Wasser noch nicht geladen" : "Wasser heute \(amountText)"
    }

    private func number(_ value: Int) -> String {
        value.formatted(.number.locale(Locale(identifier: "de_DE")))
    }
}
