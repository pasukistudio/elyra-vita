import Foundation
import SwiftData

// MARK: - TaskCompletion

/// Eine Erledigung einer wiederkehrenden Aufgabe im Haushalt: wer, wann, wie
/// viele Punkte. Schreibt nur der Server (`complete_task`, `skip_task`,
/// `undo_completion`); die App liest sie beim Abgleich und nach dem eigenen
/// Abhaken oder Auslassen.
@Model
final class TaskCompletion {
    var id: UUID = UUID()
    var householdID: UUID = UUID()
    var listID: UUID = UUID()
    var taskID: UUID = UUID()
    /// nil, wenn das Konto inzwischen gelöscht ist.
    var userID: UUID?
    /// Titel und Punkte zum Zeitpunkt des Erledigens. 0 Punkte heißt: Die
    /// Runde wurde ausgelassen (`skipped` auf dem Server; echte Haken bringen
    /// immer 1 bis 5 Punkte).
    var title: String = ""
    var points: Int = 1
    /// Fälligkeit, für die abgehakt wurde, als reines Datum.
    var dueOn: String = ""
    /// Tag auf dem Gerät, an dem abgehakt wurde.
    var doneOn: String = ""
    /// Fälligkeit, die der Server danach gesetzt hat.
    var nextDueSet: String = ""
    var createdAt: Date = Date()

    init(id: UUID = UUID(), householdID: UUID, listID: UUID, taskID: UUID) {
        self.id = id
        self.householdID = householdID
        self.listID = listID
        self.taskID = taskID
    }
}

extension TaskCompletion {
    /// Ausgelassene Runde: steht im Verlauf, bringt keine Punkte und zählt
    /// nicht als Erledigung.
    var isSkipped: Bool { points <= 0 }
}
