import Foundation
import OSLog
import SwiftData

/// Hakt eine Aufgabe mit Punkten für die Uhr ab, wie `ChoreActions` in der App:
/// Der Server entscheidet und setzt die nächste Fälligkeit selbst. Die ID der
/// Uhr wird zur ID der Erledigung, damit doppelte Zustellung und ein neuer
/// Versuch derselben Runde nichts doppelt zählen.
@MainActor
final class WatchChoreIntake {
    private let backend: ChoreBackend
    private let isSignedIn: () -> Bool
    private let refresh: () async -> Void
    /// Gerade beim Server: Dieselbe Nachricht kommt oft zweimal (Nachricht und User Info).
    private var inFlight: Set<UUID> = []
    private let logger = Logger.vita("WatchChores")

    init(
        backend: ChoreBackend = SupabaseChoreBackend(),
        isSignedIn: @escaping () -> Bool = { BackendClient.isConfigured && BackendClient.isSignedIn },
        refresh: @escaping () async -> Void = { await SyncCoordinator.shared.syncSoon() }
    ) {
        self.backend = backend
        self.isSignedIn = isSignedIn
        self.refresh = refresh
    }

    static let accountRequired = "Melde dich auf dem iPhone mit deinem Konto im Haushalt an."
    static let offline = "Das iPhone hat gerade kein Internet. Nicht gespeichert, versuch es später noch einmal."

    static let tooLate = "Zu spät angekommen: Das iPhone war zu lange nicht erreichbar. Hak die Aufgabe bitte noch einmal ab."

    /// Wie in der App, nur kommt ein zu altes Datum hier von einer späten
    /// Zustellung. Bei „bei Bedarf“ sagt die Meldung, ob der Haken nur zu früh
    /// war oder ob er wegen einer späten Zustellung nicht mehr zählt.
    static func text(
        for error: Error, request: WatchChoreRequest? = nil, now: Date = .now, calendar: Calendar = .current
    ) -> String {
        if error.localizedDescription.contains("date out of range") { return tooLate }
        if error.localizedDescription.contains("too soon") {
            let again = ChoreMessages.againAt(error).map { ", \(ChoreFormat.again($0, now: now, calendar: calendar))" } ?? ""
            if let tapped = request?.tappedAt, now.timeIntervalSince(tapped) > 2 * 60 {
                var time = Date.FormatStyle.dateTime.hour(.defaultDigits(amPM: .omitted)).minute(.twoDigits)
                    .locale(VitaFormat.locale)
                time.calendar = calendar
                time.timeZone = calendar.timeZone
                return "Nicht gezählt: Dein Haken von \(tapped.formatted(time)) kam erst spät an, "
                    + "inzwischen war schon abgehakt\(again)."
            }
            return "Das wurde gerade erst abgehakt\(again)."
        }
        return ChoreMessages.text(for: error, now: now, calendar: calendar)
    }

    /// Fragt den Server und gibt die Antwort für die Uhr an `answer`, bevor der
    /// Abgleich läuft. Läuft dieselbe Anfrage schon, kommt deren Antwort; dann
    /// geschieht hier nichts.
    func complete(_ request: WatchChoreRequest, in context: ModelContext, answer: (WatchChoreReply) -> Void) async {
        guard !inFlight.contains(request.id) else { return }
        guard isSignedIn() else {
            answer(WatchChoreReply(request: request, outcome: .failed, message: Self.accountRequired))
            return
        }
        guard PlainDay.isValid(request.expectedDue), PlainDay.isValid(request.doneOn) else {
            logger.error("Ungültiger Tag von der Uhr")
            answer(WatchChoreReply(request: request, outcome: .failed, message: "Das hat nicht geklappt. Versuch es bitte noch einmal."))
            return
        }
        inFlight.insert(request.id)
        defer { inFlight.remove(request.id) }
        // Bei Bedarf schickt die Uhr keinen Tag des Plans; der Server braucht den
        // Beginn des Plans, wie dieses iPhone ihn kennt.
        var expectedDue = request.expectedDue
        if expectedDue == WatchChoreItem.onDemandDue {
            let taskID = request.taskID
            let task = try? context.fetch(FetchDescriptor<TodoTask>(predicate: #Predicate { $0.id == taskID })).first
            if let task, task.recurrence == .onDemand, let start = task.nextDue { expectedDue = start }
        }
        let row: SyncRow
        do {
            row = try await backend.complete(
                id: request.id, task: request.taskID, expectedDue: expectedDue, doneOn: request.doneOn
            )
        } catch {
            logger.error("Abhaken von der Uhr fehlgeschlagen: \(error.localizedDescription)")
            let offline = ChoreMessages.isOffline(error)
            answer(WatchChoreReply(
                request: request,
                outcome: .failed,
                message: offline ? Self.offline : Self.text(for: error, request: request),
                keepsID: offline
            ))
            if ChoreMessages.needsRefresh(error) { await refresh() }
            return
        }
        // Der Server hat den Haken: Die Antwort ist „gespeichert“, auch wenn das
        // lokale Speichern scheitert (der Abgleich holt die Erledigung dann nach).
        do {
            try SyncLocalStore.applyCompletion(row, in: context)
            try context.save()
        } catch {
            context.rollback()
            logger.error("Erledigung von der Uhr nicht lokal gespeichert: \(error.localizedDescription)")
        }
        answer(WatchChoreReply(request: request, outcome: .done))
        // Die nächste Fälligkeit kommt mit dem Abgleich so, wie der Server sie gesetzt hat.
        await refresh()
    }
}
