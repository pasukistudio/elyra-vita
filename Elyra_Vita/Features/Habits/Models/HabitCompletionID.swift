import CryptoKit
import Foundation
import OSLog
import SwiftData

/// Feste IDs der Gewohnheits-Abschlüsse (#27). Haken zwei Geräte denselben
/// Tag ab, ist es dieselbe Zeile; Zurücknehmen und wieder Abhaken auch.
extension HabitCompletion {
    /// Die ersten 16 Bytes von sha256("<gewohnheit-id>/<JJJJ-MM-TT>"), die ID
    /// klein geschrieben, der Tag als reiner Kalendertag. Dieselbe Rechnung
    /// wie die Bucheinträge (`SyncLocalStore.entryID`) und später
    /// `private.habit_completion_id` auf dem Server.
    nonisolated static func stableID(habitID: UUID, day: String) -> UUID {
        StableID.make("\(habitID.uuidString.lowercased())/\(day)")
    }

    /// Feste ID für den Kalendertag von `day` in `calendar`.
    nonisolated static func stableID(habitID: UUID, day: Date, calendar: Calendar = .current) -> UUID {
        stableID(habitID: habitID, day: PlainDay.string(from: day, calendar: calendar))
    }

    /// Die feste ID, die zu Gewohnheit und Kalendertag des Abschlusses gehört.
    /// Hängt nicht von der Zeitzone ab (`calendarDay`).
    nonisolated func expectedID(in calendar: Calendar = .current) -> UUID {
        Self.stableID(habitID: habitID, day: calendarDay(in: calendar), calendar: calendar)
    }
}

/// UUID aus den ersten 16 Bytes von sha256(text).
nonisolated enum StableID {
    static func make(_ text: String) -> UUID {
        let digest = Array(SHA256.hash(data: Data(text.utf8)))
        return UUID(uuid: (
            digest[0], digest[1], digest[2], digest[3], digest[4], digest[5], digest[6], digest[7],
            digest[8], digest[9], digest[10], digest[11], digest[12], digest[13], digest[14], digest[15]
        ))
    }
}

/// Einmal beim Start: Vorhandene Abschlüsse bekommen ihre feste ID, Doppelte
/// desselben Tages werden einer (`HabitCompletionStore.normalize`).
///
/// Abgesichert so: eigener Kontext, ein einziges Speichern am Ende (alles
/// oder nichts); scheitert es, wird zurückgerollt und der Merker nicht
/// gesetzt, beim nächsten Start geht es von vorn los. Die Umstellung ist
/// wiederholbar, ein zweiter Lauf ändert nichts. Zusätzlich räumt die
/// Gewohnheiten-Liste beim Öffnen wie bisher auf (`removeDuplicates`).
@MainActor
enum HabitCompletionMigration {
    private static let logger = Logger.vita("HabitCompletionMigration")

    /// Merker in `UserDefaults`; die Version erlaubt eine spätere zweite Runde.
    static let doneKey = "habitCompletions.stableIDs.v1"

    enum Outcome: Equatable {
        case alreadyDone
        case done(HabitCompletionCleanup)
        case failed
    }

    @discardableResult
    static func runIfNeeded(
        container: ModelContainer,
        defaults: UserDefaults = .standard,
        calendar: Calendar = .current,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) -> Outcome {
        guard !defaults.bool(forKey: doneKey) else { return .alreadyDone }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        do {
            let cleanup = try HabitCompletionStore.normalize(in: context, calendar: calendar)
            if context.hasChanges { try save(context) }
            defaults.set(true, forKey: doneKey)
            if !cleanup.isEmpty {
                logger.info("Abschlüsse umgestellt: \(cleanup.renamed) neue IDs, \(cleanup.removed) Doppelte")
            }
            return .done(cleanup)
        } catch {
            context.rollback()
            logger.error("Umstellung der Abschlüsse fehlgeschlagen: \(error.localizedDescription, privacy: .public)")
            return .failed
        }
    }
}
