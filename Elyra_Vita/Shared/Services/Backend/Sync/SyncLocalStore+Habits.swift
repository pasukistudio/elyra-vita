import Foundation
import SwiftData

/// Gewohnheiten und ihre Abschlüsse als Zeilen (#27). Nur persönlich, nie im
/// Haushalt.
///
/// - Der Health-Tageszustand (`autoCheckedDay`, `autoPausedDay`) bleibt auf dem
///   Gerät. Nur ein heute zurückgenommener Haken hält die Automatik auf jedem
///   Gerät an (`noteRemoteUncheck`). Ein automatisch gesetzter Abschluss geht als „erledigt“ hoch wie
///   jeder andere, ohne Herkunft und ohne Messwert.
/// - Tage gehen als Text hoch ("2026-12-19"). Der Fingerabdruck enthält den
///   Text, nicht das `Date`: Nach einer Reise bleibt er gleich.
/// - Ein Abschluss trägt immer die feste ID aus Gewohnheit und Kalendertag
///   (`HabitCompletion.stableID`), auch wenn lokal noch eine andere steht.
extension SyncLocalStore {
    /// Der Server zählt Tage gregorianisch, unabhängig vom Kalender des Geräts.
    nonisolated static var habitCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    static func habitRows(
        of table: SyncTable, in context: ModelContext, calendar: Calendar = habitCalendar
    ) throws -> [String: SyncRow] {
        var result: [String: SyncRow] = [:]
        switch table {
        case .habits:
            for model in try context.fetch(FetchDescriptor<Habit>()) {
                result[SyncFormat.key(model.id)] = row(of: model, calendar: calendar)
            }
        case .habitCompletions:
            // Ohne created_at: Zurücknehmen und wieder Abhaken legt den
            // Abschluss hier neu an, auf dem Server ist es dieselbe Zeile.
            for (id, entry) in try fixedCompletions(in: context, calendar: calendar) {
                result[SyncFormat.key(id)] = [
                    "id": SyncFormat.value(id),
                    "habit_id": SyncFormat.value(entry.model.habitID),
                    "day": SyncFormat.value(entry.day),
                    "completed_at": SyncFormat.timestamp(entry.model.completedAt),
                ]
            }
        default:
            break
        }
        return result
    }

    private static func row(of model: Habit, calendar: Calendar) -> SyncRow {
        [
            "id": SyncFormat.value(model.id),
            "name": SyncFormat.value(model.name),
            "note": SyncFormat.value(model.note),
            "recurrence": SyncFormat.value(model.recurrenceRawValue),
            "weekdays_mask": SyncFormat.value(model.selectedWeekdaysMask),
            "target_count": SyncFormat.value(model.targetCount),
            "start_day": SyncFormat.value(startDay(of: model.anchorDate, calendar: calendar)),
            "time_preset": SyncFormat.value(model.timePresetRawValue),
            "reminder_hour": SyncFormat.value(model.reminderHour),
            "reminder_minute": SyncFormat.value(model.reminderMinute),
            "weekday_times": SyncFormat.value(model.weekdayTimesRaw),
            "month_day": SyncFormat.value(model.monthDay),
            "is_archived": SyncFormat.value(model.isArchived),
            "sort_order": SyncFormat.value(model.sortOrder),
            "symbol_name": SyncFormat.value(model.symbolName),
            "color_name": SyncFormat.value(model.colorName),
            "auto_metric": SyncFormat.value(model.autoMetricRaw),
            "auto_target": SyncFormat.value(model.autoTarget),
            "pauses": SyncFormat.value(model.pausesRaw),
            "created_at": SyncFormat.timestamp(model.createdAt),
        ]
    }

    /// Fingerabdruck einer Gewohnheit vom Server, so wie sie hier läge.
    static func habitFingerprint(of serverRow: SyncRow, calendar: Calendar = habitCalendar) -> String {
        let model = Habit(name: "")
        if let id = serverRow.uuid("id") { model.id = id }
        _ = apply(serverRow, to: model, calendar: calendar)
        return SyncFingerprint.of(row(of: model, calendar: calendar))
    }

    /// Wann jede Gewohnheit hier zuletzt geändert wurde (Spalte `changed_at`).
    /// Gehört nicht zum Fingerabdruck: Nur der Inhalt entscheidet, ob sie hochgeht.
    static func habitChangeDates(in context: ModelContext, now: Date = .now) throws -> [String: Date] {
        Dictionary(
            try context.fetch(FetchDescriptor<Habit>()).map { (SyncFormat.key($0.id), min($0.updatedAt, now)) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Wann eine Zeile vom Server auf ihrem Gerät geändert wurde; nil bei Zeilen
    /// ohne Angabe. Nie später als ihre Ankunft: Geht dort die Uhr vor, wäre sie
    /// sonst neuer als jede spätere Änderung.
    static func habitChangeDate(of serverRow: SyncRow) -> Date? {
        guard let changed = SyncFormat.date(fromTimestamp: serverRow.string("changed_at")) else { return nil }
        return SyncFormat.date(fromTimestamp: serverRow.string("updated_at")).map { min($0, changed) } ?? changed
    }

    /// Alle Abschlüsse nach ihrer festen ID, mit dem Tag als Text. Gibt es für
    /// denselben Tag noch mehrere, gilt der früheste wie in
    /// `HabitCompletionStore.normalize`.
    private static func fixedCompletions(
        in context: ModelContext, calendar: Calendar
    ) throws -> [UUID: (model: HabitCompletion, day: String)] {
        var result: [UUID: (model: HabitCompletion, day: String)] = [:]
        // Viele Abschlüsse teilen sich wenige Tage: jeden Tag nur einmal umrechnen.
        var days: [Date: String] = [:]
        for model in try context.fetch(FetchDescriptor<HabitCompletion>()) {
            let day = days[model.day] ?? {
                let text = PlainDay.string(from: PlainDay.storedDay(model.day, calendar: calendar), calendar: calendar)
                days[model.day] = text
                return text
            }()
            let id = HabitCompletion.stableID(habitID: model.habitID, day: day)
            if let other = result[id]?.model, other.completedAt <= model.completedAt { continue }
            result[id] = (model, day)
        }
        return result
    }

    /// Kalendertag des Startdatums. Neue Gewohnheiten tragen dort den Zeitpunkt
    /// der Anlage: Es gilt der Tag in der Zeitzone des Geräts, wie in der App.
    /// Nach dem ersten Abgleich steht dort Mitternacht; dieser Tag bleibt auch
    /// in einer anderen Zeitzone derselbe.
    nonisolated static func startDay(of anchor: Date, calendar: Calendar) -> String {
        let day = isWholeDay(anchor, calendar: calendar) ? PlainDay.storedDay(anchor, calendar: calendar) : anchor
        return PlainDay.string(from: day, calendar: calendar)
    }

    /// Mitternacht hier oder in einer anderen Zeitzone (die liegen alle auf
    /// Viertelstunden).
    private nonisolated static func isWholeDay(_ date: Date, calendar: Calendar) -> Bool {
        date == calendar.startOfDay(for: date)
            || date.timeIntervalSince1970.truncatingRemainder(dividingBy: 900) == 0
    }

    /// Legt die Zeilen an oder überschreibt den lokalen Stand mit ihnen. Liefert
    /// die IDs der Zeilen, die sich dabei geändert haben.
    @discardableResult
    static func applyHabitRows(
        _ rows: [SyncRow], to table: SyncTable, in context: ModelContext, calendar: Calendar = habitCalendar
    ) throws -> Set<String> {
        var changedIDs: Set<String> = []
        switch table {
        case .habits:
            var habits = Dictionary(
                try context.fetch(FetchDescriptor<Habit>()).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
            )
            for row in rows {
                guard let id = row.uuid("id") else { continue }
                let model = habits[id] ?? {
                    let inserted = Habit(name: "")
                    inserted.id = id
                    context.insert(inserted)
                    habits[id] = inserted
                    return inserted
                }()
                if apply(row, to: model, calendar: calendar) {
                    // Wann sie geändert wurde, nicht wann sie beim Server ankam.
                    model.updatedAt = habitChangeDate(of: row) ?? SyncFormat.date(fromTimestamp: row.string("updated_at"))
                        ?? .now
                    changedIDs.insert(SyncFormat.key(id))
                }
            }
        case .habitCompletions:
            var known = try fixedCompletions(in: context, calendar: calendar).mapValues(\.model)
            for row in rows {
                guard let id = row.uuid("id"), let habit = row.uuid("habit_id"),
                      let day = row.string("day").flatMap({ PlainDay.date(from: $0, calendar: calendar) })
                else { continue }
                var changed = false
                let model = known[id] ?? {
                    let inserted = HabitCompletion(habitID: habit, day: day, calendar: calendar)
                    inserted.id = id
                    inserted.createdAt = SyncFormat.date(fromTimestamp: row.string("created_at")) ?? .now
                    context.insert(inserted)
                    known[id] = inserted
                    changed = true
                    return inserted
                }()
                // Gewohnheit und Tag stecken in der ID; ändern kann sich nur der Zeitpunkt.
                assignTimestamp(&changed, model, \.completedAt, row.string("completed_at"))
                if changed {
                    model.updatedAt = SyncFormat.date(fromTimestamp: row.string("updated_at")) ?? .now
                    changedIDs.insert(SyncFormat.key(id))
                }
            }
        default:
            break
        }
        return changedIDs
    }

    /// Setzt nur, was sich unterscheidet; `true`, wenn sich etwas geändert hat.
    /// `autoCheckedDay` und `autoPausedDay` bleiben, wie sie auf diesem Gerät sind.
    private static func apply(_ row: SyncRow, to model: Habit, calendar: Calendar) -> Bool {
        var changed = false
        assign(&changed, model, \.name, row.string("name") ?? "")
        assign(&changed, model, \.note, row.string("note") ?? "")
        assign(&changed, model, \.recurrenceRawValue, row.string("recurrence") ?? HabitRecurrence.daily.rawValue)
        assign(&changed, model, \.selectedWeekdaysMask, row.int("weekdays_mask") ?? 0)
        assign(&changed, model, \.targetCount, row.int("target_count") ?? 1)
        assign(&changed, model, \.timePresetRawValue, row.string("time_preset") ?? HabitTimePreset.morning.rawValue)
        assign(&changed, model, \.reminderHour, row.int("reminder_hour") ?? 8)
        assign(&changed, model, \.reminderMinute, row.int("reminder_minute") ?? 0)
        assign(&changed, model, \.weekdayTimesRaw, row.string("weekday_times") ?? "")
        assign(&changed, model, \.monthDay, row.int("month_day") ?? 0)
        assign(&changed, model, \.isArchived, row.bool("is_archived") ?? false)
        assign(&changed, model, \.sortOrder, row.int("sort_order") ?? 0)
        assign(&changed, model, \.symbolName, row.string("symbol_name") ?? "")
        assign(&changed, model, \.colorName, row.string("color_name") ?? "")
        assign(&changed, model, \.autoMetricRaw, row.string("auto_metric") ?? "")
        assign(&changed, model, \.autoTarget, row.double("auto_target") ?? 0)
        assign(&changed, model, \.pausesRaw, row.string("pauses") ?? "")
        assignTimestamp(&changed, model, \.createdAt, row.string("created_at"))
        if let text = row.string("start_day"), let day = PlainDay.date(from: text, calendar: calendar),
           startDay(of: model.anchorDate, calendar: calendar) != text || !isWholeDay(model.anchorDate, calendar: calendar) {
            model.anchorDate = calendar.startOfDay(for: day)
            changed = true
        }
        return changed
    }

    /// Entfernt lokale Zeilen. Eine Gewohnheit nimmt ihre Abschlüsse mit.
    static func deleteHabitRows(
        ids: Set<UUID>, from table: SyncTable, in context: ModelContext, calendar: Calendar = habitCalendar
    ) throws {
        switch table {
        case .habits:
            try context.fetch(FetchDescriptor<HabitCompletion>()).filter { ids.contains($0.habitID) }
                .forEach(context.delete)
            try context.fetch(FetchDescriptor<Habit>()).filter { ids.contains($0.id) }.forEach(context.delete)
        case .habitCompletions:
            // Nach fester ID, damit auch Doppelte desselben Tages gehen.
            try context.fetch(FetchDescriptor<HabitCompletion>())
                .filter { ids.contains($0.id) || ids.contains($0.expectedID(in: calendar)) }
                .forEach(context.delete)
        default:
            break
        }
    }

    /// Ein anderes Gerät hat diesen Haken zurückgenommen: Gilt er für heute,
    /// hält die Health-Automatik auch hier bis morgen an, sonst hakte sie gleich
    /// wieder ab. Mit `onlyIfAutoChecked` nur, wenn sie ihn hier selbst gesetzt
    /// hat. `true`, wenn der Haken hier weichen muss; das gilt auch für einen
    /// automatischen von gestern, der erst nach Mitternacht abgeglichen wird.
    /// Speichert nicht.
    static func noteRemoteUncheck(
        _ row: SyncRow, onlyIfAutoChecked: Bool, in context: ModelContext,
        now: Date = .now, calendar: Calendar = habitCalendar
    ) throws -> Bool {
        guard let text = row.string("day"), let day = PlainDay.date(from: text, calendar: calendar),
              let habitID = row.uuid("habit_id"),
              let habit = try context.fetch(FetchDescriptor<Habit>(predicate: #Predicate { $0.id == habitID })).first,
              habit.hasHealthAutomation, !onlyIfAutoChecked || habit.isAutoChecked(on: day, calendar: calendar)
        else { return false }
        // Wirkt nur für heute.
        habit.noteManualUncheck(on: day, now: now, calendar: calendar)
        return true
    }

    /// Beim Abmelden ohne „Daten behalten“: Gewohnheiten, die der Server so
    /// hat, gehen mit ihren Abschlüssen von diesem Gerät. Was hier noch nicht
    /// abgeglichen ist (geändert, ein neuer Abschluss, ungültig, von einem
    /// anderen Konto), bleibt samt der ganzen Gewohnheit, damit kein Tag
    /// verloren geht. Liefert die Anzahl der entfernten Gewohnheiten.
    @discardableResult
    static func removeSyncedHabits(known state: SyncState, in context: ModelContext) throws -> Int {
        guard state.isSynced(.habits) else { return 0 }
        func isOnServer(_ table: SyncTable, _ id: String, _ row: SyncRow) -> Bool {
            state.fingerprints[SyncState.key(table, id)] == SyncFingerprint.of(row)
        }
        let unsynced = Set(try habitRows(of: .habitCompletions, in: context)
            .filter { !isOnServer(.habitCompletions, $0.key, $0.value) }
            .compactMap { $0.value.string("habit_id") })
        let ids = try habitRows(of: .habits, in: context)
            .filter { isOnServer(.habits, $0.key, $0.value) && !unsynced.contains($0.key) }
            .compactMap { UUID(uuidString: $0.key) }
        try deleteHabitRows(ids: Set(ids), from: .habits, in: context)
        return ids.count
    }
}

/// Die Grenzen der Datenbank (`20261226100000_habits.sql`), vor dem Hochladen
/// geprüft. Was sie verletzt, bleibt lokal liegen, statt den ganzen Abgleich
/// anzuhalten.
nonisolated enum HabitSyncRules {
    static let recurrences: Set<String> = ["daily", "weekly", "monthly", "selectedDays", "monthDay"]
    static let timePresets: Set<String> = ["morning", "noon", "evening", "custom", "noReminder"]
    /// Erlaubte Zielwerte je Kennzahl, wie `private.valid_habit_auto_target`.
    static let autoTargets: [String: ClosedRange<Decimal>] = [
        "steps": 500 ... 50000,
        "activeEnergy": 50 ... 5000,
        "workoutMinutes": 5 ... 600,
        "sleepHours": 1 ... 14,
    ]

    static func isValid(_ row: SyncRow, in table: SyncTable, now: Date = .now) -> Bool {
        switch table {
        case .habits: isValidHabit(row)
        case .habitCompletions: isValidCompletion(row, now: now)
        default: true
        }
    }

    static func isValidHabit(_ row: SyncRow) -> Bool {
        text(row["name"], max: 200) && text(row["note"], max: 10000)
            && recurrences.contains(row.string("recurrence") ?? "")
            && timePresets.contains(row.string("time_preset") ?? "")
            && int(row["weekdays_mask"], in: 0 ... 127)
            && int(row["target_count"], in: 1 ... 31)
            && int(row["reminder_hour"], in: 0 ... 23)
            && int(row["reminder_minute"], in: 0 ... 59)
            && int(row["month_day"], in: 0 ... 31)
            && int(row["sort_order"], in: Int(Int32.min) ... Int(Int32.max))
            && PlainDay.isValid(row.string("start_day") ?? "")
            && text(row["weekday_times"], max: 200) && text(row["pauses"], max: 2000)
            && text(row["symbol_name"], max: 100) && text(row["color_name"], max: 50)
            && isValidTarget(row["auto_target"], metric: row.string("auto_metric"))
    }

    /// Ohne Kennzahl genau 0, sonst 0 (kein Ziel) oder im Bereich der Kennzahl.
    static func isValidTarget(_ value: SyncValue?, metric: String?) -> Bool {
        let target: Decimal
        switch value {
        case let .number(number): target = number
        case let .int(number): target = Decimal(number)
        default: return false
        }
        guard let metric else { return false }
        if metric.isEmpty { return target == 0 }
        guard let range = autoTargets[metric] else { return false }
        return target == 0 || range.contains(target)
    }

    /// Feste ID aus Gewohnheit und Tag; der Tag zwischen 2000-01-01 und „heute
    /// in UTC plus ein Tag“.
    static func isValidCompletion(_ row: SyncRow, now: Date = .now) -> Bool {
        guard let id = row.uuid("id"), let habit = row.uuid("habit_id"), let day = row.string("day"),
              PlainDay.isValid(day), id == HabitCompletion.stableID(habitID: habit, day: day),
              let latest = PlainDay.adding(1, to: PlainDay.string(from: now, calendar: PlainDay.utc))
        else { return false }
        // Gleich lange Texte „JJJJ-MM-TT“ ordnen sich wie die Tage.
        return day >= "2000-01-01" && day <= latest
    }

    private static func int(_ value: SyncValue?, in range: ClosedRange<Int>) -> Bool {
        guard case let .int(number) = value else { return false }
        return range.contains(number)
    }

    /// Text mit höchstens `max` Zeichen, wie Postgres sie zählt (Unicode-
    /// Zeichen). Ein Nullzeichen nimmt Postgres gar nicht an.
    private static func text(_ value: SyncValue?, max: Int) -> Bool {
        guard let string = value?.stringValue else { return false }
        return string.unicodeScalars.count <= max && !string.unicodeScalars.contains("\u{0}")
    }
}
