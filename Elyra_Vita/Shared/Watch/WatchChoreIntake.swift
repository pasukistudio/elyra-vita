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
    /// Zustellung.
    static func text(for error: Error) -> String {
        if error.localizedDescription.contains("date out of range") { return tooLate }
        return ChoreMessages.text(for: error)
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
        // Bei Bedarf und einmalig schickt die Uhr keinen Tag des Plans (sondern
        // `onDemandDue` oder das Datum der Aufgabe); der Server braucht den
        // Beginn des Plans, wie dieses iPhone ihn kennt.
        var expectedDue = request.expectedDue
        let taskID = request.taskID
        if let task = try? context.fetch(FetchDescriptor<TodoTask>(predicate: #Predicate { $0.id == taskID })).first,
           let start = task.nextDue,
           task.recurrence == .once || (task.recurrence == .onDemand && expectedDue == WatchChoreItem.onDemandDue) {
            expectedDue = start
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
                message: offline ? Self.offline : Self.text(for: error),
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

    /// Nimmt einen eigenen Haken für die Uhr zurück, wie `ChoreActions.undo`:
    /// Der Server prüft, ob er der eigene ist und keine 48 Stunden alt.
    func undo(_ undo: WatchChoreUndo, in context: ModelContext, answer: (WatchChoreUndoReply) -> Void) async {
        guard !inFlight.contains(undo.id) else { return }
        guard isSignedIn() else {
            answer(WatchChoreUndoReply(id: undo.id, outcome: .failed, message: Self.accountRequired))
            return
        }
        inFlight.insert(undo.id)
        defer { inFlight.remove(undo.id) }
        do {
            try await backend.undo(id: undo.id)
        } catch where error.localizedDescription.contains("completion was undone") {
            // Schon zurückgenommen (etwa doppelt zugestellt): Das Ziel ist erreicht.
        } catch {
            logger.error("Zurücknehmen von der Uhr fehlgeschlagen: \(error.localizedDescription)")
            let offline = ChoreMessages.isOffline(error)
            answer(WatchChoreUndoReply(
                id: undo.id, outcome: .failed, message: offline ? Self.offline : ChoreMessages.text(for: error)
            ))
            return
        }
        let id = undo.id
        if let completion = try? context.fetch(FetchDescriptor<TaskCompletion>(predicate: #Predicate { $0.id == id })).first {
            ChoreUndoToast.shared.hide(id)
            context.delete(completion)
            do {
                try context.save()
            } catch {
                context.rollback()
                logger.error("Zurücknehmen von der Uhr nicht lokal gespeichert: \(error.localizedDescription)")
            }
        }
        answer(WatchChoreUndoReply(id: undo.id, outcome: .done))
        await refresh()
    }
}
