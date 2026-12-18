import Foundation
import Observation
import OSLog
import SwiftData
import Supabase

// MARK: - Server

/// Abhaken, Auslassen und Zurücknehmen mit Punkten. Alles entscheidet der
/// Server: Je Aufgabe und Fälligkeit zählt nur ein Haken (oder Auslassen), und
/// die nächste Fälligkeit setzt er selbst.
protocol ChoreBackend {
    /// Liefert die Erledigung als Zeile von `task_completions`.
    func complete(id: UUID, task: UUID, expectedDue: String, doneOn: String) async throws -> SyncRow
    /// Lässt die Runde aus; liefert die Zeile (`skipped`, 0 Punkte).
    func skip(id: UUID, task: UUID, expectedDue: String, doneOn: String) async throws -> SyncRow
    func undo(id: UUID) async throws
}

struct SupabaseChoreBackend: ChoreBackend {
    func complete(id: UUID, task: UUID, expectedDue: String, doneOn: String) async throws -> SyncRow {
        try await BackendClient.shared.rpc("complete_task", params: [
            "completion_id": SyncFormat.key(id),
            "task": SyncFormat.key(task),
            "expected_due": expectedDue,
            "done_on": doneOn,
        ]).execute().value
    }

    func skip(id: UUID, task: UUID, expectedDue: String, doneOn: String) async throws -> SyncRow {
        try await BackendClient.shared.rpc("skip_task", params: [
            "skip_id": SyncFormat.key(id),
            "task": SyncFormat.key(task),
            "expected_due": expectedDue,
            "done_on": doneOn,
        ]).execute().value
    }

    func undo(id: UUID) async throws {
        try await BackendClient.shared.rpc("undo_completion", params: ["completion_id": SyncFormat.key(id)]).execute()
    }
}

// MARK: - ChoreActions

/// Abhaken einer Aufgabe mit Punkten aus einer Ansicht heraus.
///
/// Ohne Netz geht es nicht: Wer zuerst abhakt, bekommt die Punkte, und das
/// weiß nur der Server. Die App merkt sich deshalb keinen Haken für später,
/// sondern sagt es gleich. Ein erneuter Versuch derselben Runde nutzt dieselbe
/// ID, damit eine verlorene Antwort nichts doppelt zählt.
@MainActor
@Observable
final class ChoreActions {
    var errorMessage: String?
    private(set) var working: Set<UUID> = []

    @ObservationIgnored private let backend: ChoreBackend
    @ObservationIgnored private let refresh: () async -> Void
    /// Ohne angemeldetes Konto geht keine Anfrage an den Server.
    @ObservationIgnored private let isSignedIn: () -> Bool
    /// "Aufgabe/Fälligkeit" zur ID des laufenden Versuchs.
    @ObservationIgnored private var pendingIDs: [String: UUID] = [:]
    @ObservationIgnored private let logger = Logger.vita("Chores")

    init(
        backend: ChoreBackend = SupabaseChoreBackend(),
        isSignedIn: @escaping () -> Bool = { BackendClient.isConfigured && BackendClient.isSignedIn },
        refresh: @escaping () async -> Void = { await SyncCoordinator.shared.syncSoon() }
    ) {
        self.backend = backend
        self.isSignedIn = isSignedIn
        self.refresh = refresh
    }

    private static let accountRequired = "Dafür brauchst du ein Konto im Haushalt. Melde dich unter Profil › Haushalt und Konto an."

    /// Hakt die aktuelle Runde ab. Die Fälligkeit rückt nicht hier vor, sondern
    /// mit dem nächsten Abgleich so, wie der Server sie gesetzt hat.
    @discardableResult
    func complete(_ task: TodoTask, in context: ModelContext, now: Date = .now, calendar: Calendar = .current) async -> Bool {
        guard !working.contains(task.id) else { return false }
        guard isSignedIn() else {
            errorMessage = Self.accountRequired
            return false
        }
        let today = PlainDay.string(from: now, calendar: calendar)
        guard let due = task.nextDue else {
            errorMessage = "Für diese Aufgabe fehlt die Fälligkeit. Öffne sie und speichere sie noch einmal."
            return false
        }
        // Ein Haken je Aufgabe und Tag: Wer heute schon abgehakt hat, kann erst morgen wieder.
        let taskID = task.id
        let completions = (try? context.fetch(FetchDescriptor<TaskCompletion>(predicate: #Predicate { $0.taskID == taskID }))) ?? []
        // Ausgelassene Runden zählen dabei nicht: Danach geht der Haken am selben Tag.
        let lastDoneOn = completions.filter { !$0.isSkipped }.map(\.doneOn).max()
        var expectedDue = due
        var key = "\(SyncFormat.key(task.id))/\(due)"
        if task.recurrence == .once {
            // Einmalig: jederzeit, auch vor dem Datum, aber nur ein Haken.
            guard !task.isOnceDone(completions: completions) else {
                errorMessage = "Das ist schon erledigt."
                return false
            }
        } else if task.recurrence == .onDemand {
            // Bei Bedarf: jederzeit, auch mehrmals direkt nacheinander. Ein
            // Doppeltipp während des laufenden Versuchs scheitert oben an `working`.
            // Ein neuer Versuch nach einem Verbindungsfehler nimmt dieselbe ID,
            // bis ein neuer Haken (von irgendwem) dazukommt.
            let latest = completions.filter { !$0.isSkipped }.max { $0.createdAt < $1.createdAt }
            key = "\(SyncFormat.key(task.id))/demand/\(latest.map { SyncFormat.key($0.id) } ?? "-")"
        } else if let count = task.count(completions: completions, today: today) {
            // x-mal pro Woche/Monat: jeder Tag des Zeitraums, einmal am Tag.
            if count.isComplete {
                errorMessage = "Für \(count.recurrence.currentPeriod) ist schon alles abgehakt."
                return false
            }
            if count.doneToday {
                errorMessage = "Heute ist schon abgehakt. Das nächste Mal geht ab morgen."
                return false
            }
            guard count.canCompleteToday else {
                errorMessage = PlainDay.date(from: count.planStart, calendar: calendar)
                    .map { "Noch nicht fällig. Abhaken geht ab \(ChoreFormat.day($0, now: now, calendar: calendar))" }
                    ?? "Das ist noch nicht fällig."
                return false
            }
            expectedDue = count.periodStart
            key = "\(SyncFormat.key(task.id))/\(today)"
        } else if !TodoRecurrenceRules.canComplete(
            recurrence: task.recurrence, intervalDays: task.intervalDays, weekdays: task.weekdays, nextDue: due,
            today: today, lastDoneOn: lastDoneOn
        ) {
            let earliest = TodoRecurrenceRules.earliestDay(
                recurrence: task.recurrence, intervalDays: task.intervalDays, weekdays: task.weekdays, nextDue: due,
                lastDoneOn: lastDoneOn
            ).flatMap { PlainDay.date(from: $0, calendar: calendar) }
            errorMessage = earliest.map { "Noch nicht fällig. Abhaken geht ab \(ChoreFormat.day($0, now: now, calendar: calendar))" }
                ?? "Das ist noch nicht fällig."
            return false
        }

        let id = pendingIDs[key] ?? UUID()
        pendingIDs[key] = id
        working.insert(task.id)
        defer { working.remove(task.id) }
        do {
            let row = try await backend.complete(id: id, task: task.id, expectedDue: expectedDue, doneOn: today)
            pendingIDs[key] = nil
            try SyncLocalStore.applyCompletion(row, in: context)
            try context.save()
            if let saved = row.uuid("id"),
               let completion = try? context.fetch(FetchDescriptor<TaskCompletion>(predicate: #Predicate { $0.id == saved })).first {
                ChoreUndoToast.shared.show(completion)
            }
            await refresh()
            return true
        } catch {
            // Nur ohne Netz kann der Server den Haken trotzdem haben: dann dieselbe ID nochmal.
            if !ChoreMessages.isOffline(error) { pendingIDs[key] = nil }
            logger.error("Abhaken fehlgeschlagen: \(error.localizedDescription)")
            errorMessage = ChoreMessages.text(for: error)
            if ChoreMessages.needsRefresh(error) { await refresh() }
            return false
        }
    }

    /// Lässt die fällige oder überfällige Runde aus, ohne Punkte. Die nächste
    /// Fälligkeit setzt der Server (siehe `TodoRecurrenceRules.afterSkip`);
    /// zurücknehmen geht wie bei einem Haken.
    @discardableResult
    func skip(_ task: TodoTask, in context: ModelContext, now: Date = .now, calendar: Calendar = .current) async -> Bool {
        guard !working.contains(task.id) else { return false }
        guard isSignedIn() else {
            errorMessage = Self.accountRequired
            return false
        }
        let today = PlainDay.string(from: now, calendar: calendar)
        guard let due = task.nextDue,
              TodoRecurrenceRules.canSkip(recurrence: task.recurrence, nextDue: due, today: today) else {
            errorMessage = "Auslassen geht nur bei einer Runde, die heute dran oder überfällig ist."
            return false
        }
        let key = "skip/\(SyncFormat.key(task.id))/\(due)"
        let id = pendingIDs[key] ?? UUID()
        pendingIDs[key] = id
        working.insert(task.id)
        defer { working.remove(task.id) }
        do {
            let row = try await backend.skip(id: id, task: task.id, expectedDue: due, doneOn: today)
            pendingIDs[key] = nil
            try SyncLocalStore.applyCompletion(row, in: context)
            try context.save()
            if let saved = row.uuid("id"),
               let completion = try? context.fetch(FetchDescriptor<TaskCompletion>(predicate: #Predicate { $0.id == saved })).first {
                ChoreUndoToast.shared.show(completion)
            }
            await refresh()
            return true
        } catch {
            if !ChoreMessages.isOffline(error) { pendingIDs[key] = nil }
            logger.error("Auslassen fehlgeschlagen: \(error.localizedDescription)")
            errorMessage = ChoreMessages.text(for: error)
            if ChoreMessages.needsRefresh(error) { await refresh() }
            return false
        }
    }

    /// Nimmt einen eigenen Haken zurück (bis 48 Stunden danach).
    @discardableResult
    func undo(_ completion: TaskCompletion, in context: ModelContext) async -> Bool {
        let taskID = completion.taskID
        guard !working.contains(taskID) else { return false }
        guard isSignedIn() else {
            errorMessage = Self.accountRequired
            return false
        }
        working.insert(taskID)
        defer { working.remove(taskID) }
        do {
            try await backend.undo(id: completion.id)
            ChoreUndoToast.shared.hide(completion.id)
            context.delete(completion)
            try context.save()
            await refresh()
            return true
        } catch {
            logger.error("Zurücknehmen fehlgeschlagen: \(error.localizedDescription)")
            errorMessage = ChoreMessages.text(for: error)
            return false
        }
    }
}

// MARK: - Zustand einer Zeile

/// Was eine Aufgabe mit Punkten in ihrer Zeile zeigt.
struct ChoreRowState {
    /// Für die aktuelle Fälligkeit schon abgehakt (bis der Abgleich die nächste
    /// bringt), bei einer Anzahl: im Zeitraum erreicht.
    var isDoneForCurrentDue: Bool
    var last: TaskCompletion?
    var lastName: String?
    var canUndoLast: Bool
    var isWorking: Bool
    var isOverdue: Bool
    /// Stand bei „x-mal pro Woche/Monat“, sonst nil.
    var count: ChoreCount?
    /// Der Haken von heute, auch wenn die nächste Fälligkeit schon gesetzt ist.
    var doneToday: TaskCompletion?
    var doneTodayName: String?
    var canUndoDoneToday = false
    /// Die fällige oder überfällige Runde lässt sich auslassen (nur wenn der
    /// Server es kennt).
    var canSkip = false
    var isOnDemand = false
    /// Einmalig mit Punkten: Datum statt Runde, nach dem Haken erledigt.
    var isOnce = false

    /// Der Haken, den „Haken zurücknehmen“ in dieser Zeile meint: bei „heute
    /// erledigt“ genau dieser, sonst der letzte. Nil, wenn es nicht geht.
    var undoable: TaskCompletion? {
        if let doneToday { return canUndoDoneToday ? doneToday : nil }
        return canUndoLast ? last : nil
    }

    @MainActor
    /// `skipping`: Der Server kennt das Auslassen (`SyncCoordinator.skippingAvailable`).
    /// `section`: Abschnitt der Zeile. Eine Aufgabe „bei Bedarf“ steht unter
    /// „Bei Bedarf“ immer offen da und nur unter „Erledigt heute“ als erledigt.
    /// `tick`: der Haken, für den die Zeile unter „Erledigt heute“ steht.
    static func make(
        for task: TodoTask, completions: [TaskCompletion], me: UUID?, isWorking: Bool, skipping: Bool = false,
        section: ChoreSection? = nil, tick: TaskCompletion? = nil, now: Date = .now, calendar: Calendar = .current
    ) -> ChoreRowState {
        let all = completions.filter { $0.taskID == task.id }
        // Ausgelassene Runden sind keine Erledigungen: nicht „zuletzt“, nicht „heute erledigt“.
        let mine = all.filter { !$0.isSkipped }
        let last = mine.max { $0.createdAt < $1.createdAt }
        let today = PlainDay.string(from: now, calendar: calendar)
        let count = task.count(completions: mine, today: today)
        let isOnDemand = task.recurrence == .onDemand
        let isOnce = task.recurrence == .once
        let done = isOnDemand ? false
            : isOnce ? task.isOnceDone(completions: mine)
            : count?.isComplete ?? task.nextDue.map { due in mine.contains { $0.dueOn == due } } ?? false
        // Schon ausgelassen, aber die neue Fälligkeit ist noch nicht da.
        let skippedCurrent = task.nextDue.map { due in all.contains { $0.isSkipped && $0.dueOn == due } } ?? false
        let doneToday = tick ?? (isOnDemand && section != .doneToday ? nil
            : mine.filter { $0.doneOn == today }.max { $0.createdAt < $1.createdAt })
        return ChoreRowState(
            isDoneForCurrentDue: done,
            last: last,
            lastName: last.map { ChoreNames.name(for: $0.userID, me: me) },
            canUndoLast: last.map { TodoRecurrenceRules.canUndo(userID: $0.userID, createdAt: $0.createdAt, me: me, now: now) } ?? false,
            isWorking: isWorking,
            // Bei einer Anzahl verfällt, was nicht geschafft ist; überfällig wird
            // nichts. Bei Bedarf ist nie etwas fällig, einmalig nur mit Datum.
            isOverdue: count == nil && !isOnDemand && !done && !skippedCurrent
                && TodoRecurrenceRules.isOverdue(
                    nextDue: isOnce ? task.onceDay(calendar: calendar) : task.nextDue, today: today
                ),
            count: count,
            doneToday: doneToday,
            doneTodayName: doneToday.map { ChoreNames.name(for: $0.userID, me: me) },
            canUndoDoneToday: doneToday.map {
                TodoRecurrenceRules.canUndo(userID: $0.userID, createdAt: $0.createdAt, me: me, now: now)
            } ?? false,
            canSkip: skipping && !done && !skippedCurrent && !isWorking
                && TodoRecurrenceRules.canSkip(recurrence: task.recurrence, nextDue: task.nextDue, today: today),
            isOnDemand: isOnDemand,
            isOnce: isOnce
        )
    }
}

// MARK: - Namen

/// Namen der Haushaltsmitglieder für Verlauf und Zeilen.
@MainActor
enum ChoreNames {
    #if DEBUG
    /// Für Bildschirmfotos ohne Konto (siehe `ChoreDemo`).
    static var demoNames: [UUID: String] = [:]
    static var demoMe: UUID?
    #endif

    static var me: UUID? {
        #if DEBUG
        if let demoMe { return demoMe }
        #endif
        return BackendClient.isConfigured ? BackendClient.shared.auth.currentUser?.id : nil
    }

    /// Alle im Haushalt, ich selbst zuerst, dann nach Namen. Ohne passende
    /// Angabe gilt der erste Haushalt.
    static func memberIDs(household: UUID?, me: UUID?) -> [UUID] {
        var ids: [UUID] = []
        #if DEBUG
        ids = Array(demoNames.keys)
        #endif
        if ids.isEmpty {
            let households = HouseholdService.shared.households
            ids = (households.first { $0.id == household } ?? households.first)?.members.map(\.id) ?? []
        }
        if let me, !ids.contains(me) { ids.append(me) }
        return ids.sorted { left, right in
            if (left == me) != (right == me) { return left == me }
            return name(for: left, me: me).localizedStandardCompare(name(for: right, me: me)) == .orderedAscending
        }
    }

    static func name(for user: UUID?, me: UUID?) -> String {
        guard let user else { return "Ehemaliges Mitglied" }
        if user == me { return "Du" }
        #if DEBUG
        if let name = demoNames[user] { return name }
        #endif
        let members = HouseholdService.shared.households.flatMap(\.members)
        return members.first { $0.id == user }?.name ?? "Mitglied"
    }
}

// MARK: - Texte

enum ChoreFormat {
    private static let weekdayNames = ["Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag", "Sonntag"]
    static let weekdayShort = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"]

    /// „Jeden Samstag“, „Jeden Tag“, „Alle 3 Tage“.
    static func schedule(recurrence: TodoRecurrence, weekday: Int?, intervalDays: Int) -> String {
        schedule(recurrence: recurrence, weekdays: weekday.map(WeekdayMask.bit) ?? 0, intervalDays: intervalDays)
    }

    /// „Jeden Samstag“, „Mo, Do und Sa“, „Jeden Tag“ (alle sieben), „Alle 3 Tage“,
    /// „2× pro Woche“. `wide` schreibt mehrere Tage aus („Montag, Donnerstag und
    /// Samstag“) und „2-mal pro Woche“, für VoiceOver.
    static func schedule(
        recurrence: TodoRecurrence, weekdays: Int, intervalDays: Int, times: Int = 1, wide: Bool = false
    ) -> String {
        switch recurrence {
        case .perWeek, .perMonth:
            let period = recurrence == .perWeek ? "pro Woche" : "pro Monat"
            return wide ? "\(times)-mal \(period)" : "\(times)× \(period)"
        case .none: return "Einmalig"
        case .onDemand: return "Bei Bedarf"
        case .once: return "Einmalig"
        case .weekly:
            let days = WeekdayMask.days(weekdays)
            switch days.count {
            case 0: return "Wöchentlich"
            case 1: return "Jeden \(weekdayNames[days[0] - 1])"
            case 7: return "Jeden Tag"
            default:
                let names = days.map { wide ? weekdayNames[$0 - 1] : weekdayShort[$0 - 1] }
                return names.dropLast().joined(separator: ", ") + " und " + (names.last ?? "")
            }
        case .interval:
            return intervalDays == 1 ? "Jeden Tag" : "Alle \(intervalDays) Tage"
        }
    }

    /// Der Plan einer Aufgabe, wie ihn die Zeile zeigt.
    static func schedule(of task: TodoTask, wide: Bool = false) -> String {
        schedule(recurrence: task.recurrence, weekdays: task.weekdays, intervalDays: task.intervalDays, times: task.times,
                 wide: wide)
    }

    static func points(_ points: Int) -> String {
        points == 1 ? "1 Punkt" : "\(points) Punkte"
    }

    /// „heute“, „gestern“, „morgen“ oder „Sa, 19. Dez.“.
    static func day(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let offset = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        switch offset {
        case 0: return "heute"
        case -1: return "gestern"
        case 1: return "morgen"
        default:
            var style = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(VitaFormat.locale)
            style.calendar = calendar
            style.timeZone = calendar.timeZone
            return date.formatted(style)
        }
    }

    /// „heute 10:12“, „gestern 18:30“, „Mo, 14. Dez.“.
    static func moment(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let text = day(date, now: now, calendar: calendar)
        let offset = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        guard (-1 ... 0).contains(offset) else { return text }
        return "\(text) \(time(date, calendar: calendar))"
    }

    /// Uhrzeit immer zweistellig („01:34“), überall bei den Haken gleich.
    static func time(_ date: Date, calendar: Calendar = .current) -> String {
        var style = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(VitaFormat.locale)
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }
}
