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

/// Ein Eintrag für jetzt, je einer für jeden Zeitpunkt, an dem eine
/// Gewohnheit dran wird (30 Minuten vorher, ohne Uhrzeit 18 Uhr), und einer ab
/// Mitternacht samt den Zeitpunkten des Folgetags. Einträge kosten kein
/// Budget; neue Stände lädt die Uhr-App.
struct SnapshotProvider: TimelineProvider {
    /// Beispielwerte für die Galerie der Zifferblätter.
    static var sample: WatchWidgetSnapshot {
        WatchWidgetSnapshot(
            water: .init(day: .now, totalMilliliters: 1250, goalMilliliters: 2500),
            habits: .init(day: .now, items: [
                .init(name: "Lesen", isDone: true, minutes: 7 * 60),
                .init(name: "Vitamine", isDone: false, minutes: 8 * 60),
                .init(name: "Spazieren", isDone: true, minutes: 12 * 60),
                .init(name: "Dehnen", isDone: false, minutes: 18 * 60),
                .init(name: "Tagebuch", isDone: false),
            ], hasTimes: true)
        )
    }

    /// Für die Vorschau: 8:10 (Vitamine dran) und 14:00 (nichts dran).
    static var previewMorning: Date { Calendar.current.date(bySettingHour: 8, minute: 10, second: 0, of: .now)! }
    static var previewAfternoon: Date { Calendar.current.date(bySettingHour: 14, minute: 0, second: 0, of: .now)! }

    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: Self.sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        let snapshot = context.isPreview ? Self.sample : WatchWidgetStorage.load()
        completion(SnapshotEntry(date: .now, snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        completion(Self.timeline(for: WatchWidgetStorage.load(), now: Date()))
    }

    static func timeline(for snapshot: WatchWidgetSnapshot, now: Date) -> Timeline<SnapshotEntry> {
        let dates = [now] + HabitGlance.changeDates(for: snapshot, after: now)
        return Timeline(entries: dates.map { SnapshotEntry(date: $0, snapshot: snapshot) }, policy: .atEnd)
    }
}
