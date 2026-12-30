import Foundation
import SwiftData

/// Erster Abgleich der Gewohnheiten ohne Duplikate (#27).
///
/// Bis zum Abgleich lagen Gewohnheiten nur auf dem jeweiligen Gerät; dieselbe
/// Gewohnheit hat auf zwei Geräten deshalb zwei IDs. Einmal je Konto und Gerät,
/// nachdem die Gewohnheiten vom Server geladen sind und bevor lokale zum ersten
/// Mal hochgehen:
///
/// - Eine lokale Gewohnheit, die der Server nicht kennt (kein Fingerabdruck),
///   geht in einer Server-Gewohnheit auf, wenn beide gleich sind. **Gleich**
///   heißt: gleicher Name ohne Groß/Klein und Leerzeichen und dieselbe
///   Wiederholung samt Wochentagen, Anzahl oder Tag im Monat. Jede
///   Server-Gewohnheit nimmt höchstens eine lokale auf.
/// - Ihre Abschlüsse gehen auf die Server-Gewohnheit und bekommen deren feste
///   ID. Kennt auch der Server den Tag, bleibt dessen Abschluss. Kein Tag geht
///   verloren, auch wenn der Server ihn als zurückgenommen kennt: Auf diesem
///   Gerät war er erledigt.
/// - Die Einstellungen (Uhrzeit, Farbe, Health-Ziel, Pausen, Notiz, Startdatum)
///   kommen vom Server. Das sagt die App vorher an (`HabitSyncConsent.mergeNotice`).
/// - Dieselbe Gewohnheit (gleiche ID) nach dem Wiedereinschalten wird nicht
///   zusammengelegt; dort gilt die neuere Änderung (`SyncEngine`).
/// - Archivierte und nur ähnliche Gewohnheiten bleiben, wie sie sind: lieber
///   einmal doppelt als etwas verlieren.
///
/// Wiederholbar: Die Paare stehen im Abgleichstand (`SyncState.habitMergePlan`),
/// bevor sich etwas ändert, und alles wird mit einem einzigen Speichern
/// übernommen. Bricht es dazwischen ab, gelten beim nächsten Lauf dieselben
/// Paare; sonst nähme eine Server-Gewohnheit dann noch eine zweite lokale auf.
@MainActor
enum HabitFirstMerge {
    struct Result: Equatable {
        /// Lokale Gewohnheiten, die in einer vom Server aufgegangen sind.
        var habits = 0
        /// IDs der Abschlüsse, die jetzt zu einer Server-Gewohnheit gehören.
        var movedCompletions: Set<String> = []
    }

    /// Welche lokale Gewohnheit in welcher vom Server aufgeht (ID zu ID).
    /// Ändert nichts.
    static func plan(state: SyncState, in context: ModelContext) throws -> [String: String] {
        // Feste Reihenfolge: Von mehreren gleichen zählt jeweils die älteste.
        let habits = try context.fetch(FetchDescriptor<Habit>()).sorted {
            ($0.createdAt, SyncFormat.key($0.id)) < ($1.createdAt, SyncFormat.key($1.id))
        }
        var free: [String: [UUID]] = [:]
        for habit in habits where isFromServer(habit, state) {
            if let signature = signature(habit) { free[signature, default: []].append(habit.id) }
        }
        var plan: [String: String] = [:]
        for habit in habits where isOnlyHere(habit, state) {
            guard let signature = signature(habit), let target = free[signature]?.first else { continue }
            free[signature]?.removeFirst()
            plan[SyncFormat.key(habit.id)] = SyncFormat.key(target)
        }
        return plan
    }

    /// Führt die geplanten Paare zusammen und speichert. Ein Paar, das seit dem
    /// Planen nicht mehr passt (umbenannt, archiviert, gelöscht), bleibt getrennt.
    @discardableResult
    static func apply(
        _ plan: [String: String], state: SyncState, in context: ModelContext,
        calendar: Calendar = SyncLocalStore.habitCalendar, defaults: UserDefaults = .standard
    ) throws -> Result {
        guard !plan.isEmpty else { return Result() }
        let habits = Dictionary(
            try context.fetch(FetchDescriptor<Habit>()).map { (SyncFormat.key($0.id), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var pairs: [UUID: (local: Habit, server: Habit)] = [:]
        for (localID, serverID) in plan {
            guard let local = habits[localID], let server = habits[serverID],
                  isOnlyHere(local, state), isFromServer(server, state),
                  let signature = signature(local), signature == self.signature(server) else { continue }
            pairs[local.id] = (local, server)
        }
        guard !pairs.isEmpty else { return Result() }

        var result = Result(habits: pairs.count)
        let completions = try context.fetch(FetchDescriptor<HabitCompletion>())
        let targets = Set(pairs.values.map(\.server.id))
        var taken = Set(completions.filter { targets.contains($0.habitID) }.map { $0.expectedID(in: calendar) })
        // Doppelte desselben Tages: Es gilt der früheste, wie in `normalize`.
        for completion in completions.sorted(by: { $0.completedAt < $1.completedAt }) {
            guard let pair = pairs[completion.habitID] else { continue }
            let day = PlainDay.string(from: completion.calendarDay(in: calendar), calendar: calendar)
            let id = HabitCompletion.stableID(habitID: pair.server.id, day: day)
            guard taken.insert(id).inserted else {
                context.delete(completion)
                continue
            }
            completion.id = id
            completion.habitID = pair.server.id
            result.movedCompletions.insert(SyncFormat.key(id))
        }

        for (local, server) in pairs.values {
            // Der Health-Tageszustand gehört zum Gerät, nicht zu den
            // Einstellungen: Wer heute hier zurückgenommen hat, bekommt den
            // Haken nicht gleich wieder.
            server.autoCheckedDay = [server.autoCheckedDay, local.autoCheckedDay].compactMap(\.self).max()
            server.autoPausedDay = [server.autoPausedDay, local.autoPausedDay].compactMap(\.self).max()
            // Vor dem Speichern: Der Verweis zählt erst, wenn es die alte nicht mehr gibt.
            HabitMergeAliases.remember(local.id, as: server.id, in: defaults)
            context.delete(local)
        }
        try context.save()
        return result
    }

    /// Was zwei Gewohnheiten gleich macht: Name und Wiederholung mit allem, was
    /// zu ihr gehört. nil heißt: wird nie zusammengelegt.
    static func signature(_ habit: Habit) -> String? {
        let name = RecipeFirstMerge.normalized(habit.name)
        guard !habit.isArchived, !name.isEmpty,
              let recurrence = HabitRecurrence(rawValue: habit.recurrenceRawValue) else { return nil }
        let detail = switch recurrence {
        case .daily: 0
        case .weekly, .monthly: max(habit.targetCount, 1)
        case .selectedDays: habit.selectedWeekdaysMask
        case .monthDay: habit.monthDay
        }
        return [name, recurrence.rawValue, String(detail)].joined(separator: "\u{1E}")
    }

    private static func isFromServer(_ habit: Habit, _ state: SyncState) -> Bool {
        state.fingerprints[SyncState.key(.habits, SyncFormat.key(habit.id))] != nil
    }

    private static func isOnlyHere(_ habit: Habit, _ state: SyncState) -> Bool {
        let key = SyncState.key(.habits, SyncFormat.key(habit.id))
        return state.fingerprints[key] == nil && !state.ignored.contains(key)
    }
}

/// Alte IDs zusammengelegter Gewohnheiten und die ID, unter der sie weiterleben.
/// Eine schon angezeigte Mitteilung, ein „In 10 Minuten“ oder ein Haken, der
/// noch von der Uhr unterwegs ist, trägt die alte ID und soll trotzdem zählen.
nonisolated enum HabitMergeAliases {
    private static let key = "habitSync.mergedIDs"

    static func remember(_ old: UUID, as new: UUID, in defaults: UserDefaults = .standard) {
        let old = SyncFormat.key(old), new = SyncFormat.key(new)
        // Was früher in der alten aufging, lebt jetzt in der neuen weiter. So
        // bleibt es bei einem Schritt, auch nach mehrmaligem Zusammenlegen.
        var aliases = (defaults.dictionary(forKey: key) ?? [:]).mapValues { $0 as? String == old ? new : $0 }
        aliases[old] = new
        aliases[new] = nil
        defaults.set(aliases, forKey: key)
    }

    /// Diese Gewohnheiten gibt es (wieder) selbst: Ihre IDs meinen keine andere mehr.
    static func forget(_ ids: Set<String>, in defaults: UserDefaults = .standard) {
        guard let aliases = defaults.dictionary(forKey: key), aliases.keys.contains(where: ids.contains) else { return }
        defaults.set(aliases.filter { !ids.contains($0.key) }, forKey: key)
    }

    /// Die heutige ID; unverändert, wenn die Gewohnheit nie zusammengelegt wurde.
    static func current(_ id: UUID, in defaults: UserDefaults = .standard) -> UUID {
        (defaults.dictionary(forKey: key)?[SyncFormat.key(id)] as? String).flatMap(UUID.init(uuidString:)) ?? id
    }

    /// Dasselbe für die ID als Text, wie sie in Mitteilungen steht (klein geschrieben).
    static func current(_ idText: String, in defaults: UserDefaults = .standard) -> String {
        UUID(uuidString: idText).map { SyncFormat.key(current($0, in: defaults)) } ?? idText.lowercased()
    }

    /// Dieselbe Gewohnheit, wie sie jetzt gilt. Der Abgleich kann sie entfernt
    /// haben, während eine Seite oder ein Blatt sie noch zeigt: Nach dem
    /// Zusammenlegen ist es die gemeinsame, sonst nil.
    @MainActor
    static func live(_ habit: Habit, in context: ModelContext, defaults: UserDefaults = .standard) throws -> Habit? {
        if isLive(habit) { return habit }
        return try self.habit(habit.id, in: context, defaults: defaults)
    }

    @MainActor
    static func isLive(_ habit: Habit) -> Bool {
        habit.modelContext != nil && !habit.isDeleted
    }

    /// Die Gewohnheit zu einer ID, auch zu einer alten.
    @MainActor
    static func habit(_ id: UUID, in context: ModelContext, defaults: UserDefaults = .standard) throws -> Habit? {
        func fetch(_ id: UUID) throws -> Habit? {
            try context.fetch(FetchDescriptor<Habit>(predicate: #Predicate { $0.id == id })).first
        }
        if let habit = try fetch(id) { return habit }
        let current = current(id, in: defaults)
        return current == id ? nil : try fetch(current)
    }
}
