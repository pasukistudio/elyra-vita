import Foundation
import SwiftData

// MARK: - TodoList

@Model
final class TodoList {
    var id: UUID = UUID()
    var name: String = ""
    var ownerIdentifier: String = ""
    var shareIdentifier: String = ""
    var isArchived: Bool = false
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    /// Haushaltspunkte: Wiederkehrende Aufgaben bringen der Person Punkte, die
    /// sie erledigt. Nur in geteilten Listen einstellbar.
    var countsPoints: Bool = false

    init(name: String) {
        let timestamp = Date()
        id = UUID()
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        createdAt = timestamp
        updatedAt = timestamp
    }

    func update(name: String) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        self.name = trimmedName
        updatedAt = .now
    }
}

// MARK: - TodoTask

@Model
final class TodoTask {
    var id: UUID = UUID()
    var listID: UUID = UUID()
    var title: String = ""
    var note: String = ""
    var dueDate: Date?
    var priority: Int = 1
    var sortOrder: Int = 0
    var isCompleted: Bool = false
    var completedAt: Date?
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    // Haushaltspunkte (siehe `TodoRecurrence`). Gelten nur in Listen, die Punkte
    // zählen; sonst ist die Aufgabe eine gewöhnliche.
    /// "none", "weekly", "interval", "per_week", "per_month", "on_demand" oder "once".
    var recurrenceRawValue: String = "none"
    /// Abstand in Tagen bei "interval" (1…365).
    var intervalDays: Int = 1
    /// Wochentag bei "weekly": 1 = Montag … 7 = Sonntag. Bei mehreren Tagen der
    /// erste gewählte (für ältere App-Stände, die nur einen Tag kennen).
    var weekday: Int?
    /// Gewählte Wochentage bei "weekly" als Bitmaske (1 = Montag … 64 = Sonntag,
    /// siehe `WeekdayMask`). 0 heißt: nur `weekday` (Stand vor den mehreren Tagen).
    var weekdaysMask: Int = 0
    /// Anzahl je Zeitraum bei "per_week" (1…7) und "per_month" (1…28); sonst 0.
    var timesPerPeriod: Int = 0
    /// Punkte für eine Erledigung (1…5).
    var points: Int = 1
    /// Nächste Fälligkeit als reines Datum ("2026-12-19"). Führt der Server:
    /// Die App setzt sie nur, wenn sich der Wiederholungsplan ändert.
    var nextDue: String?
    /// Uhrzeit der Erinnerung in Minuten nach Mitternacht; nil = keine.
    var reminderMinutes: Int?
    /// Gewähltes SF-Symbol. Leer heißt automatisch nach dem Namen (`TaskSymbol`).
    var symbolName: String = ""
    /// Schlüssel aus `HabitColor` (z. B. "blue"). Leer heißt Farbe der Aufgaben.
    var colorName: String = ""

    init(
        listID: UUID,
        title: String,
        note: String = "",
        dueDate: Date? = nil,
        priority: Int = 1,
        sortOrder: Int = 0
    ) {
        let timestamp = Date()
        id = UUID()
        self.listID = listID
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.note = note
        self.dueDate = dueDate
        self.priority = min(max(priority, 0), 2)
        self.sortOrder = sortOrder
        createdAt = timestamp
        updatedAt = timestamp
    }

    func update(
        title: String? = nil,
        note: String? = nil,
        dueDate: Date?? = nil,
        priority: Int? = nil,
        isCompleted: Bool? = nil,
        symbolName: String? = nil,
        colorName: String? = nil
    ) {
        if let title {
            let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedTitle.isEmpty {
                self.title = trimmedTitle
            }
        }
        if let note {
            self.note = note
        }
        if let dueDate {
            self.dueDate = dueDate
        }
        if let priority {
            self.priority = min(max(priority, 0), 2)
        }
        if let isCompleted {
            self.isCompleted = isCompleted
            completedAt = isCompleted ? .now : nil
        }
        if let symbolName {
            self.symbolName = symbolName
        }
        if let colorName {
            self.colorName = colorName
        }
        updatedAt = .now
    }
}

// MARK: - Sortierung

extension TodoTask {
    /// Datum für die Reihenfolge: bei wiederkehrenden Aufgaben die nächste
    /// Fälligkeit. „Bei Bedarf“ hat keine und bleibt in ihrer Reihenfolge.
    var sortDate: Date? {
        dueDate ?? (isRecurring && recurrence != .onDemand ? nextDueDate : nil)
    }

    /// Reihenfolge offener Aufgaben, gemeinsam für den Tab und die Listenansicht:
    /// Aufgaben mit Datum zuerst (frühestes oben), dann `sortOrder`, dann Anlagedatum.
    static func isInOpenOrder(_ first: TodoTask, _ second: TodoTask) -> Bool {
        switch (first.sortDate, second.sortDate) {
        case let (firstDate?, secondDate?) where firstDate != secondDate:
            return firstDate < secondDate
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        default:
            if first.sortOrder != second.sortOrder {
                return first.sortOrder < second.sortOrder
            }
            return first.createdAt < second.createdAt
        }
    }
}
