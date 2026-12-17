import RelevanceKit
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
    /// Gewicht im Smart-Stapel; `nil` lässt watchOS frei entscheiden.
    var relevance: TimelineEntryRelevance? = nil
}

/// Ein Eintrag für jetzt, je einer für jeden Zeitpunkt, an dem eine
/// Gewohnheit dran wird (30 Minuten vorher, ohne Uhrzeit 18 Uhr), und einer ab
/// Mitternacht samt den Zeitpunkten des Folgetags. Einträge kosten kein
/// Budget; neue Stände lädt die Uhr-App.
struct SnapshotProvider: TimelineProvider {
    /// Nur das Gewohnheiten-Widget meldet dem Smart-Stapel, wann es wichtig ist.
    var ranksHabits = false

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
        completion(Self.timeline(for: WatchWidgetStorage.load(), now: Date(), ranksHabits: ranksHabits))
    }

    func relevance() async -> WidgetRelevance<Void> {
        guard ranksHabits else { return WidgetRelevance([]) }
        let intervals = HabitUrgency.dueIntervals(for: WatchWidgetStorage.load(), after: Date())
        return WidgetRelevance(intervals.map {
            WidgetRelevanceAttribute(context: .date(from: $0.start, to: $0.end))
        })
    }

    static func timeline(for snapshot: WatchWidgetSnapshot, now: Date, ranksHabits: Bool) -> Timeline<SnapshotEntry> {
        let dates = [now] + HabitGlance.changeDates(for: snapshot, after: now)
        let entries = dates.map { date in
            SnapshotEntry(date: date, snapshot: snapshot,
                          relevance: ranksHabits ? relevance(of: snapshot, at: date) : nil)
        }
        return Timeline(entries: entries, policy: .atEnd)
    }

    private static func relevance(of snapshot: WatchWidgetSnapshot, at date: Date) -> TimelineEntryRelevance {
        switch HabitUrgency(habits: snapshot.habits(on: date), at: date) {
        case .due: TimelineEntryRelevance(score: 100)
        case .missed: TimelineEntryRelevance(score: 40)
        case .none: TimelineEntryRelevance(score: 0)
        }
    }
}
