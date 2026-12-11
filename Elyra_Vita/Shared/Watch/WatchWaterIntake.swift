import Foundation
import OSLog
import SwiftData

/// Nimmt eine Wassermenge von der Uhr an: prüft den Wert, ignoriert doppelte
/// IDs und legt ein `WaterEntry` mit der ID der Uhr an.
@MainActor
enum WatchWaterIntake {
    private static let logger = Logger(subsystem: "de.pasukistudio.elyra-vita", category: "WatchWater")

    /// Ergebnis und, bei neuem Eintrag, der gespeicherte Eintrag.
    static func book(
        _ request: WatchWaterRequest,
        in context: ModelContext
    ) -> (reply: WatchWaterReply, entry: WaterEntry?) {
        func reply(_ outcome: WatchWaterReply.Outcome) -> WatchWaterReply {
            WatchWaterReply(id: request.id, outcome: outcome)
        }
        guard request.isValid else { return (reply(.rejected), nil) }

        let requestID = request.id
        let existing = (try? context.fetchCount(
            FetchDescriptor<WaterEntry>(predicate: #Predicate { $0.id == requestID })
        )) ?? 0
        if existing > 0 { return (reply(.duplicate), nil) }

        let entry = WaterEntry(id: request.id, date: request.createdAt, amount: request.milliliters)
        context.insert(entry)
        do {
            try context.save()
            return (reply(.booked), entry)
        } catch {
            context.rollback()
            logger.error("Wasser von der Uhr nicht gespeichert: \(error.localizedDescription)")
            return (reply(.rejected), nil)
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
            favorites: WaterFavorites.load()
        )
    }
}
