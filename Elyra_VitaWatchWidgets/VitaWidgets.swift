import SwiftUI
import WidgetKit

@main
struct ElyraVitaWidgetBundle: WidgetBundle {
    var body: some Widget {
        WaterWidget()
        HabitsWidget()
    }
}

// MARK: - Zeitleiste

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WatchWidgetSnapshot
}

/// Ein Eintrag für jetzt und einer ab Mitternacht, damit ein alter Tag auch
/// ohne neuen Start der App nicht stehen bleibt. Neue Stände lädt die Uhr-App.
struct SnapshotProvider: TimelineProvider {
    /// Beispielwerte für die Galerie der Zifferblätter.
    static var sample: WatchWidgetSnapshot {
        WatchWidgetSnapshot(
            water: .init(day: .now, totalMilliliters: 1250, goalMilliliters: 2500),
            habits: .init(day: .now, items: [
                .init(name: "Lesen", isDone: true),
                .init(name: "Spazieren", isDone: true),
                .init(name: "Dehnen", isDone: false),
                .init(name: "Vitamine", isDone: false),
            ])
        )
    }

    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: Self.sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        let snapshot = context.isPreview ? Self.sample : WatchWidgetStorage.load()
        completion(SnapshotEntry(date: .now, snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let now = Date()
        let snapshot = WatchWidgetStorage.load()
        var entries = [SnapshotEntry(date: now, snapshot: snapshot)]
        let calendar = Calendar.current
        if let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) {
            entries.append(SnapshotEntry(date: midnight, snapshot: snapshot))
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}
