import Foundation
import OSLog
import SwiftData

/// Nimmt ein Gewicht von der Uhr an: prüft den Wert, ignoriert doppelte IDs
/// und legt einen `WeightEntry` mit der ID der Uhr an.
@MainActor
enum WatchWeightIntake {
    private static let logger = Logger.vita("WatchWeight")

    /// Ergebnis und, bei neuem Eintrag, der gespeicherte Eintrag.
    static func book(
        _ request: WatchWeightRequest,
        in context: ModelContext
    ) -> (reply: WatchWeightReply?, entry: WeightEntry?) {
        func reply(_ outcome: WatchWeightReply.Outcome) -> WatchWeightReply {
            WatchWeightReply(id: request.id, outcome: outcome)
        }
        guard request.isValid else { return (reply(.rejected), nil) }

        let requestID = request.id
        let existing = (try? context.fetchCount(
            FetchDescriptor<WeightEntry>(predicate: #Predicate { $0.id == requestID })
        )) ?? 0
        if existing > 0 { return (reply(.duplicate), nil) }

        let entry = WeightEntry(
            id: request.id,
            date: request.createdAt,
            weightKilograms: request.kilograms
        )
        context.insert(entry)
        do {
            try context.save()
            return (reply(.booked), entry)
        } catch {
            // Ohne Antwort schickt die Uhr den Eintrag später noch einmal;
            // „abgelehnt“ würde ihn dort für immer verwerfen.
            context.rollback()
            logger.error("Gewicht von der Uhr nicht gespeichert: \(error.localizedDescription)")
            return (nil, nil)
        }
    }

    /// Neuester Eintrag nach Datum: der Stand für die Uhr.
    static func latestState(in context: ModelContext) -> WatchWeightState {
        var descriptor = FetchDescriptor<WeightEntry>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 1
        guard let latest = (try? context.fetch(descriptor))?.first else {
            return WatchWeightState(kilograms: nil, date: nil)
        }
        return WatchWeightState(kilograms: latest.weightKilograms, date: latest.date)
    }
}
