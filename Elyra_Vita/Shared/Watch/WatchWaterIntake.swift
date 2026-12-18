import Foundation
import OSLog
import SwiftData

/// Nimmt eine Wassermenge von der Uhr an: prüft den Wert, ignoriert doppelte
/// IDs und legt ein `WaterEntry` mit der ID der Uhr an.
@MainActor
enum WatchWaterIntake {
    private static let logger = Logger.vita("WatchWater")

    /// Ergebnis und, bei neuem Eintrag, der gespeicherte Eintrag.
    static func book(
        _ request: WatchWaterRequest,
        in context: ModelContext,
        defaults: UserDefaults = .standard
    ) -> (reply: WatchWaterReply?, entry: WaterEntry?) {
        func reply(_ outcome: WatchWaterReply.Outcome) -> WatchWaterReply {
            WatchWaterReply(id: request.id, outcome: outcome)
        }
        guard request.isValid else { return (reply(.rejected), nil) }
        // Die Uhr hat die Menge schon zurückgenommen, bevor sie ankam.
        if isCancelled(request.id, defaults: defaults) { return (reply(.undone), nil) }

        let requestID = request.id
        let existing = (try? context.fetchCount(
            FetchDescriptor<WaterEntry>(predicate: #Predicate { $0.id == requestID })
        )) ?? 0
        if existing > 0 { return (reply(.duplicate), nil) }

        // Geht die Uhr weit vor, zählt die Zeit des iPhones (keine Buchung in der Zukunft).
        let entry = WaterEntry(
            id: request.id, date: BookingLimit.clamped(timestamp: request.createdAt), amount: request.milliliters
        )
        context.insert(entry)
        do {
            try context.save()
            return (reply(.booked), entry)
        } catch {
            // Ohne Antwort schickt die Uhr den Eintrag später noch einmal;
            // „abgelehnt“ würde ihn dort für immer verwerfen.
            context.rollback()
            logger.error("Wasser von der Uhr nicht gespeichert: \(error.localizedDescription)")
            return (nil, nil)
        }
    }

    private static let cancelledKey = "watch.cancelledWater"
    private static let cancelledLimit = 200

    /// IDs, die die Uhr zurückgenommen hat. Kommt die Menge danach noch an,
    /// wird sie nicht mehr gebucht.
    static func isCancelled(_ id: UUID, defaults: UserDefaults = .standard) -> Bool {
        (defaults.stringArray(forKey: cancelledKey) ?? []).contains(id.uuidString)
    }

    /// Nimmt eine Menge zurück: merkt die ID (auch wenn die Menge noch nicht da
    /// ist) und löscht den Eintrag, falls er schon gebucht war. `true`, wenn
    /// ein Eintrag gelöscht wurde. Mehrfaches Aufrufen schadet nicht.
    static func undo(
        _ undo: WatchWaterUndo,
        in context: ModelContext?,
        defaults: UserDefaults = .standard
    ) -> Bool {
        var ids = defaults.stringArray(forKey: cancelledKey) ?? []
        if !ids.contains(undo.id.uuidString) {
            ids.append(undo.id.uuidString)
            defaults.set(Array(ids.suffix(cancelledLimit)), forKey: cancelledKey)
        }
        guard let context else { return false }
        let undoID = undo.id
        let entries = (try? context.fetch(
            FetchDescriptor<WaterEntry>(predicate: #Predicate { $0.id == undoID })
        )) ?? []
        guard !entries.isEmpty else { return false }
        for entry in entries { context.delete(entry) }
        do {
            try context.save()
            return true
        } catch {
            context.rollback()
            logger.error("Wasser der Uhr nicht zurückgenommen: \(error.localizedDescription)")
            return false
        }
    }

    /// Summe des heutigen Tages: der Stand für die Uhr.
    static func todayState(
        in context: ModelContext,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> WatchWaterState {
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? now
        let entries = (try? context.fetch(FetchDescriptor<WaterEntry>(
            predicate: #Predicate { $0.date >= start && $0.date < end }
        ))) ?? []
        return WatchWaterState(
            totalMilliliters: entries.reduce(0) { $0 + $1.amount },
            day: start,
            favorites: WaterFavorites.load(),
            goalMilliliters: waterGoal(in: context)
        )
    }

    private static func waterGoal(in context: ModelContext) -> Int? {
        // Ohne Profil im Schema (Tests mit Teilschema) gäbe die Abfrage einen Absturz.
        guard context.container.schema.entities.contains(where: { $0.name == "UserSettings" }) else { return nil }
        return (try? context.fetch(FetchDescriptor<UserSettings>()))?.first?.waterGoalML
    }
}
