import Foundation
import SwiftData

struct SyncReport: Equatable {
    var uploaded = 0
    var deletedOnServer = 0
    var received = 0
    var removedLocally = 0
    /// Lokale Rezepte, Bücher und Gewohnheiten, die beim ersten Abgleich in denen vom Server aufgingen.
    var merged = 0
}

enum SyncError: Error, LocalizedError, Equatable {
    /// Mit Bestätigung (`force`) darf der Abgleich trotzdem löschen.
    case tooManyDeletions(count: Int)
    /// Die Gewohnheiten wurden inzwischen vom Server gelöscht, die Zustimmung
    /// dieses Geräts gilt nicht mehr. Der Abgleich fängt das selbst ab.
    case habitsErased

    var errorDescription: String? {
        switch self {
        case let .tooManyDeletions(count):
            "Abgleich angehalten: \(count) Einträge würden auf einmal auf dem Server gelöscht."
        case .habitsErased:
            "Deine Gewohnheiten wurden vom Server gelöscht."
        }
    }
}

/// Gleicht SwiftData mit dem Server ab.
///
/// - Erst herunterladen, dann hochladen. Eine Zeile, die hier seit dem letzten
///   Abgleich geändert wurde, wird nicht überschrieben und danach hochgeladen:
///   Pro Zeile gewinnt die zuletzt eingetroffene ganze Zeile.
/// - Auf dem Server gelöscht bleibt gelöscht.
/// - Zwei Ausnahmen bei Gewohnheiten: Wurde dieselbe hier und woanders geändert,
///   gilt die neuere Änderung. Und solange dieses Gerät nach dem Einschalten
///   nicht alles gemeldet hat (`SyncState.habitsReported`), bleibt hier, was
///   woanders gelöscht wurde, und gilt danach wieder überall.
/// - Jeder Schritt darf wiederholt werden; der Zustand wird nach jeder Tabelle
///   gesichert.
struct SyncEngine {
    let backend: SyncBackend
    let store: SyncStateStore
    /// Ab so vielen Löschungen auf einmal (und mehr als der Hälfte) hält der Abgleich an.
    var deletionLimit = 20
    /// Ob die App den Abgleich der Gewohnheiten anbietet. Sonst wird der Server
    /// gar nicht erst danach gefragt.
    var offersHabits = false
    /// Die Nummer, mit der die Person dem Abgleich ihrer Gewohnheiten zugestimmt
    /// hat (`HabitSyncConsent`). Ohne Zustimmung (nil) bleibt alles davon auf dem Gerät.
    var habitEpoch: Int?
    /// Der Server kennt `habitEpoch` nicht mehr, weil auf einem anderen Gerät
    /// gelöscht wurde. Hier bleibt alles, nur der Abgleich der Gewohnheiten endet.
    var onHabitsErased: (@MainActor () -> Void)?
    /// Hier merkt sich der erste Abgleich die alten IDs zusammengelegter Gewohnheiten.
    var defaults: UserDefaults = .standard
    /// Der Abgleich hat hier Gewohnheiten oder Haken geändert oder Gewohnheiten
    /// zusammengelegt: Die Erinnerungen stimmen nicht mehr. Höchstens einmal je
    /// Lauf und auch, wenn er danach scheitert. Die eigenen Zeilen, die nur
    /// zurückkommen, zählen nicht.
    var onHabitsChanged: (@MainActor () -> Void)?

    /// `localChanges`: ob seit dem letzten vollständigen Lauf hier etwas
    /// gespeichert wurde (`SyncLocalChanges`). Ohne lokale Änderung wird ein
    /// Bereich nur hochgeladen, wenn vom Server etwas kam. Im Zweifel `true`.
    @MainActor
    func run(scope: UUID, context: ModelContext, force: Bool = false, localChanges: Bool = true) async throws -> SyncReport {
        var state = store.load()
        let loaded = state
        var report = SyncReport()
        let formatBefore = state.format
        let recipesBefore = state.recipesAvailable
        let habitsBefore = state.isSynced(.habits) ? state.habitsEpoch : nil
        let ownerBefore = store.owner()
        try SyncOwnership(store: store, user: scope, defaults: defaults).claim(&state, in: context)
        try await upgradeFormatIfPossible(state: &state, context: context)
        try await detectSkippingIfPossible(state: &state)
        try await detectRecipesIfPossible(state: &state)
        try await detectHabitsIfPossible(for: scope, state: &state)

        // Erst das Persönliche, dann jeder Haushalt, in dem die Person Mitglied ist.
        let households = try await backend.households()
        try removeLeftHouseholds(current: Set(households.map(SyncFormat.key)), state: &state, context: context, report: &report)
        // Hochladen darf nur entfallen, wenn sich weder hier noch am Abgleich
        // selbst etwas geändert hat (Konto, Format, offene Übernahmen, Haushalte).
        let uploadOnlyAfterReceiving = !force && !localChanges
            && state.format == formatBefore && state.recipesAvailable == recipesBefore
            && (state.isSynced(.habits) ? state.habitsEpoch : nil) == habitsBefore
            && ownerBefore == SyncFormat.key(scope)
            && report == SyncReport()
            && state.pendingPointsMerge.isEmpty && state.pendingWeekdaysMerge.isEmpty
            && state.pendingTimesMerge.isEmpty && state.pendingOnDemandMerge.isEmpty
            && state.pendingOnceMerge.isEmpty && state.pendingStyleMerge.isEmpty
        do {
            try await run(scope: scope, household: nil, state: &state, context: context, report: &report, force: force,
                          uploadOnlyAfterReceiving: uploadOnlyAfterReceiving)
        } catch SyncError.habitsErased {
            // Während dieses Laufs gelöscht. Gewohnheiten kommen zuletzt an die
            // Reihe, das übrige Persönliche ist also schon oben.
            try endHabitSync(for: scope, state: &state)
        }
        for household in households {
            try await run(scope: household, household: SyncFormat.key(household), state: &state,
                          context: context, report: &report, force: force,
                          uploadOnlyAfterReceiving: uploadOnlyAfterReceiving)
        }

        // Alles ist einmal neu geladen; was noch hier wartet, hat der Server nicht mehr.
        state.pendingPointsMerge = []
        state.pendingWeekdaysMerge = []
        state.pendingTimesMerge = []
        state.pendingOnDemandMerge = []
        state.pendingOnceMerge = []
        state.pendingStyleMerge = []
        if Self.mustSave(state, loaded: loaded, now: .now) {
            state.lastSyncAt = .now
            try store.save(state)
        }
        return report
    }

    /// Ein Lauf ohne Änderung schreibt die Datei nicht neu. Nur der Zeitpunkt
    /// für die Anzeige nach einem Neustart wird alle paar Minuten nachgetragen.
    static func mustSave(_ state: SyncState, loaded: SyncState, now: Date) -> Bool {
        guard state == loaded, let saved = loaded.lastSyncAt, saved <= now else { return true }
        return now.timeIntervalSince(saved) >= 10 * 60
    }

    /// Ein Bereich: `household` ist nil für das Persönliche, sonst die Haushalt-ID.
    /// `uploadOnlyAfterReceiving`: Hier wurde nichts geändert; hochgeladen wird
    /// nur, wenn der Server für den Bereich etwas Neues hatte (zum Beispiel die
    /// Liste zu einem Eintrag, der bisher auf sie wartete).
    @MainActor
    private func run(
        scope: UUID, household: String?, state: inout SyncState, context: ModelContext,
        report: inout SyncReport, force: Bool, uploadOnlyAfterReceiving: Bool
    ) async throws {
        // Zuerst den Zählerstand, dann die Zeilen: Was dazwischen geändert wird,
        // kommt beim nächsten Mal.
        let upTo = try await backend.sequence(of: scope)
        var deletedRemotely: Set<String> = []
        var serverHadNews = false
        var habitsChanged = false
        // Gewohnheiten, die trotz Löschmarke bleiben.
        var keptHabits: Set<String> = []
        // Auch, wenn das Herunterladen mittendrin scheitert.
        defer { if habitsChanged { onHabitsChanged?() } }

        // Jede Gruppe ab ihrem eigenen Zählerstand (siehe `SyncTableGroup`).
        for group in state.syncedGroups(household: household) {
            let cursor = state.cursor(of: group, household: household)
            guard upTo > cursor else { continue }
            serverHadNews = true
            for table in group.tables {
                let rows = try await backend.rows(table, scope: scope, after: cursor, upTo: upTo)
                let changed = try receive(rows, table: table, household: household, state: &state, context: context,
                                          report: &report, deletedRemotely: &deletedRemotely, keptHabits: &keptHabits)
                if changed, group == .habits { habitsChanged = true }
                // Was schon übernommen ist, muss als bekannt gelten, auch wenn es
                // später abbricht. Der Zählerstand folgt erst am Ende.
                try store.save(state)
            }
            state.setCursor(upTo, of: group, household: household)
            try store.save(state)
        }
        if let household {
            try await receiveCompletions(household: scope, key: household, upTo: upTo, state: &state, context: context)
        } else if state.isSynced(.recipes), !state.recipesMerged {
            // Einmal je Konto und Gerät, nach dem Herunterladen und vor dem
            // ersten Hochladen der Rezepte: Gleiche werden eins.
            let merged = try RecipeFirstMerge.merge(state: state, in: context)
            report.merged += merged.recipes + merged.books
            state.recipesMerged = true
            try store.save(state)
            if !merged.isEmpty { serverHadNews = true }
        }
        if household == nil, state.isSynced(.habits), !state.habitsMerged {
            try mergeHabits(state: &state, context: context, report: &report, deletedRemotely: &deletedRemotely,
                            habitsChanged: &habitsChanged)
        }
        let reportsHabits = household == nil && state.isSynced(.habits) && !state.habitsReported
        if reportsHabits { serverHadNews = true }

        // Gleich, nicht erst nach dem Hochladen.
        if habitsChanged {
            habitsChanged = false
            onHabitsChanged?()
        }

        // Nichts geändert, hier wie dort: Das Lesen und Vergleichen aller
        // lokalen Zeilen entfällt.
        if uploadOnlyAfterReceiving, !serverHadNews { return }

        try await upload(household: household, state: &state, context: context, report: &report,
                         deletedRemotely: deletedRemotely, force: force)
        if reportsHabits { state.habitsReported = true }
        try store.save(state)
    }

    /// Einmal je Konto und Gerät, nach dem Herunterladen und vor dem ersten
    /// Hochladen der Gewohnheiten: Gleiche werden eins (`HabitFirstMerge`).
    @MainActor
    private func mergeHabits(
        state: inout SyncState, context: ModelContext, report: inout SyncReport, deletedRemotely: inout Set<String>,
        habitsChanged: inout Bool
    ) throws {
        // Erst die Paare sichern, dann ändern: Nach einem Abbruch gelten dieselben.
        let plan = try state.habitMergePlan ?? HabitFirstMerge.plan(state: state, in: context)
        state.habitMergePlan = plan
        try store.save(state)
        let merged = try HabitFirstMerge.apply(plan, state: state, in: context, defaults: defaults)
        report.merged += merged.habits
        if merged.habits > 0 { habitsChanged = true }
        // Kam ein solcher Tag eben als zurückgenommen vom Server, gilt er
        // wieder und geht noch in diesem Lauf hoch.
        deletedRemotely.subtract(merged.movedCompletions.map { SyncState.key(.habitCompletions, $0) })
        state.habitsMerged = true
        state.habitMergePlan = nil
        try store.save(state)
    }

    // MARK: - Haushaltspunkte

    /// Kennt der Server neue Spalten (Haushaltspunkte, mehrere Wochentage,
    /// Anzahl je Zeitraum, Symbol und Farbe …), wechseln die Fingerabdrücke auf
    /// sie. Zeilen, die sich hier seit dem letzten Abgleich nicht geändert haben, bekommen den
    /// neuen Fingerabdruck und gelten nicht als geändert; sonst würden sie die
    /// Angaben der anderen mit leeren oder alten Werten überschreiben
    /// (Wiederholung, Auswahl der Tage, Anzahl). Danach wird alles einmal neu
    /// geladen, weil die Zeilen bisher ohne die neuen Spalten ankamen.
    /// Ein hier schon gewähltes Symbol (oder eine Farbe) bleibt und geht danach hoch.
    @MainActor
    private func upgradeFormatIfPossible(state: inout SyncState, context: ModelContext) async throws {
        guard state.format < SyncState.currentFormat else { return }
        if !state.includesPoints {
            guard try await backend.supportsHouseholdPoints() else { return }
        }
        var target = 1
        var weekdays = state.includesWeekdays
        if !weekdays { weekdays = try await backend.supportsMultipleWeekdays() }
        if weekdays {
            // Die Migrationen kommen der Reihe nach: Anzahl nur mit mehreren
            // Wochentagen, „bei Bedarf“ nur mit der Anzahl, „einmalig“ nur mit
            // „bei Bedarf“, Symbol und Farbe nur mit „einmalig“.
            var times = state.includesTimes
            if !times { times = try await backend.supportsTimesPerPeriod() }
            if times {
                var onDemand = state.includesOnDemand
                if !onDemand { onDemand = try await backend.supportsOnDemand() }
                if onDemand {
                    var once = state.includesOnce
                    if !once { once = try await backend.supportsOnce() }
                    target = once ? (try await backend.supportsTaskStyle() ? 6 : 5) : 4
                } else {
                    target = 3
                }
            } else {
                target = 2
            }
        }
        let from = state.format
        guard target > from else { return }
        let tables = Set(SyncLocalStore.pointsColumns.keys).union(SyncLocalStore.weekdaysColumns.keys)
            .union(SyncLocalStore.timesColumns.keys).union(SyncLocalStore.onDemandColumns.keys)
            .union(SyncLocalStore.onceColumns.keys).union(SyncLocalStore.styleColumns.keys)
        for table in tables {
            let local = try SyncLocalStore.rows(of: table, in: context, format: target)
            let prefix = "\(table.rawValue)/"
            let mergesStyle = target >= 6 && SyncLocalStore.styleColumns[table] != nil
            for (key, stored) in state.fingerprints where key.hasPrefix(prefix) {
                // Hier gelöscht: Das Löschen geht wie bisher hoch.
                guard let row = local[String(key.dropFirst(prefix.count))] else { continue }
                // Auch unveränderte: Bricht der Lauf ab und wird hier danach etwas
                // geändert, darf das die Wahl der anderen nicht leeren.
                if mergesStyle { state.pendingStyleMerge.insert(key) }
                if SyncFingerprint.of(SyncLocalStore.row(row, in: table, format: from)) == stored {
                    // Der Server hat noch kein Symbol und keine Farbe.
                    state.fingerprints[key] = SyncFingerprint.of(SyncLocalStore.withoutStyle(row, in: table))
                    continue
                }
                if from == 0 {
                    state.pendingPointsMerge.insert(key)
                } else if from == 1 {
                    state.pendingWeekdaysMerge.insert(key)
                } else if from == 2 {
                    state.pendingTimesMerge.insert(key)
                } else if from == 3 {
                    state.pendingOnDemandMerge.insert(key)
                    // Von 3 gleich auf 5: Auch „einmalig“ kannte die App bis eben nicht.
                    if target >= 5 { state.pendingOnceMerge.insert(key) }
                } else if from == 4 {
                    state.pendingOnceMerge.insert(key)
                }
            }
        }
        state.cursor = 0
        for household in state.householdCursors.keys { state.householdCursors[household] = 0 }
        state.format = target
        try store.save(state)
    }

    /// Kennt der Server das Auslassen, bietet die App es an. Die Migration kommt
    /// nach der Anzahl je Zeitraum; vorher wird gar nicht erst gefragt. Einmal
    /// bekannt, bleibt es so.
    @MainActor
    private func detectSkippingIfPossible(state: inout SyncState) async throws {
        guard state.includesTimes, !state.skippingAvailable else { return }
        guard try await backend.supportsSkipping() else { return }
        state.skippingAvailable = true
        try store.save(state)
    }

    /// Kennt der Server Rezepte, gleicht die App sie ab, beim ersten Mal mit
    /// eigenem Zählerstand ab 0 (siehe `SyncTableGroup`). Vorher bleiben sie
    /// wie bisher nur auf dem Gerät. Einmal bekannt, bleibt es so.
    @MainActor
    private func detectRecipesIfPossible(state: inout SyncState) async throws {
        guard !state.recipesAvailable else { return }
        guard try await backend.supportsRecipes() else { return }
        state.recipesAvailable = true
        try store.save(state)
    }

    /// Gewohnheiten nur, wenn der Server sie kennt und die Person zugestimmt hat.
    /// Gefragt wird der Server auch ohne Zustimmung, damit die App den Schalter
    /// erst zeigt, wenn er etwas bewirkt.
    @MainActor
    private func detectHabitsIfPossible(for user: UUID, state: inout SyncState) async throws {
        let before = (state.habitsAvailable, state.habitsEnabled)
        if offersHabits, !state.habitsAvailable {
            state.habitsAvailable = try await backend.supportsHabits()
        }
        state.habitsEnabled = offersHabits && habitEpoch != nil
        if state.isSynced(.habits) {
            // Vor allem anderen: Nach dem Löschen auf einem anderen Gerät darf
            // dieses nichts mehr laden oder hochladen.
            guard try await backend.habitSyncStatus() == habitEpoch.map({ HabitSyncStatus(epoch: $0, hasConsent: true) })
            else {
                try endHabitSync(for: user, state: &state)
                return
            }
            if state.habitsEpoch != habitEpoch {
                try store.updateRowOwners { $0.add(state.syncedHabitKeys, to: user) }
                state.forgetHabits()
                state.habitsEpoch = habitEpoch
                state.habitsEnabled = true
                try store.save(state)
            }
        }
        if (state.habitsAvailable, state.habitsEnabled) != before { try store.save(state) }
    }

    /// Auf einem anderen Gerät vom Server gelöscht: Hier bleibt alles, aber
    /// nichts davon gilt noch als abgeglichen.
    @MainActor
    private func endHabitSync(for user: UUID, state: inout SyncState) throws {
        // Zuerst die Zustimmung: Bricht es danach ab, ist der Abgleich schon aus.
        onHabitsErased?()
        try store.updateRowOwners { $0.add(state.syncedHabitKeys, to: user) }
        state.forgetHabits()
        try store.save(state)
    }

    /// Erledigungen eines Haushalts. Nur lesen: Geschrieben werden sie über
    /// `complete_task` und `undo_completion`. Eigener Zählerstand, beim ersten Mal ab 0.
    @MainActor
    private func receiveCompletions(
        household: UUID, key: String, upTo: Int, state: inout SyncState, context: ModelContext
    ) async throws {
        guard state.includesPoints else { return }
        let after = state.completionCursors[key] ?? 0
        guard upTo > after else { return }
        let rows = try await backend.completions(household: household, after: after, upTo: upTo)
        for row in rows {
            try SyncLocalStore.applyCompletion(row, in: context)
        }
        try context.save()
        state.completionCursors[key] = upTo
        try store.save(state)
    }

    /// Ein Haushalt, in dem die Person nicht mehr Mitglied ist (ausgetreten,
    /// entfernt, Haushalt gelöscht): seine Zeilen verschwinden von diesem Gerät.
    @MainActor
    private func removeLeftHouseholds(
        current: Set<String>, state: inout SyncState, context: ModelContext, report: inout SyncReport
    ) throws {
        // Erledigungen aus Haushalten, in denen die Person nicht (mehr) ist.
        let removedCompletions = try SyncLocalStore.removeCompletions(keeping: current, in: context)
        if removedCompletions > 0 { try context.save() }
        let left = Set(state.householdOf.values).union(state.householdCursors.keys)
            .union(state.completionCursors.keys).union(state.householdsWithGroupCursors).subtracting(current)
        guard !left.isEmpty else { return }
        // Einträge vor Listen löschen ist nicht nötig: `delete` nimmt Einträge mit der Liste mit.
        // Was nur der Person gehört, berührt das Verlassen eines Haushalts nie.
        for table in SyncTable.allCases where !table.group.isPersonalOnly {
            let prefix = "\(table.rawValue)/"
            let ids = state.householdOf.filter { left.contains($0.value) && $0.key.hasPrefix(prefix) }
                .map { String($0.key.dropFirst(prefix.count)) }
            try SyncLocalStore.delete(ids: ids, from: table, in: context)
            report.removedLocally += ids.count
            for id in ids {
                let key = SyncState.key(table, id)
                state.householdOf[key] = nil
                state.fingerprints[key] = nil
                state.forgetParents(of: table, id: id)
            }
        }
        for household in left {
            state.keptLocal = state.keptLocal.filter { !$0.key.hasPrefix("\(household)/") }
            state.householdCursors[household] = nil
            state.completionCursors[household] = nil
            state.forgetGroupCursors(household: household)
        }
        try context.save()
        try store.save(state)
    }

    /// Zu welchem Haushalt gehört eine lokale Zeile? nil heißt persönlich.
    /// Neue Einträge gehören dorthin, wo ihr erstes Elternteil (die Liste) liegt.
    /// Ein neues Rezept gehört in den Haushalt seines Buchs (`recipeHouseholds`).
    private func household(
        of table: SyncTable, id: String, row: SyncRow, state: SyncState, recipeHouseholds: [String: String]
    ) -> String? {
        if let known = state.householdOf[SyncState.key(table, id)] { return known }
        if table == .recipes { return recipeHouseholds[id] }
        if let parent = table.parents.first, let parentID = row.uuid(parent.column) {
            return state.householdOf[SyncState.key(parent.table, SyncFormat.key(parentID))]
        }
        return nil
    }

    /// Neue Rezepte in einem Buch eines Haushalts: Rezept-ID zum Haushalt.
    /// Ein Haushaltsbuch enthält nur Rezepte des Haushalts; liegt ein neues
    /// Rezept in Büchern mehrerer Haushalte, gilt der erste nach ID. Seine
    /// Einträge in anderen Büchern bleiben dann hier (der Editor lässt das
    /// nicht zu, siehe `RecipeBookScopes`).
    static func recipeHouseholds(entries: [String: SyncRow], state: SyncState) -> [String: String] {
        var result: [String: String] = [:]
        for entry in entries.values {
            guard let book = entry.uuid("book_id"), let recipe = entry.uuid("recipe_id"),
                  let household = state.householdOf[SyncState.key(.recipeBooks, SyncFormat.key(book))] else { continue }
            let key = SyncFormat.key(recipe)
            if let existing = result[key], existing <= household { continue }
            result[key] = household
        }
        return result
    }

    // MARK: - Herunterladen

    /// Übernimmt Zeilen vom Server. `true`, wenn sich hier dadurch etwas geändert hat.
    @MainActor
    private func receive(
        _ rows: [SyncRow], table: SyncTable, household: String?, state: inout SyncState, context: ModelContext,
        report: inout SyncReport, deletedRemotely: inout Set<String>, keptHabits: inout Set<String>
    ) throws -> Bool {
        guard !rows.isEmpty else { return false }
        var local = try SyncLocalStore.rows(of: table, in: context, format: state.format)
        var toRemove: [String] = []
        var toApply: [SyncRow] = []
        // ID zum Fingerabdruck davor (leer, wenn die Zeile neu ist).
        var applied: [String: String] = [:]
        // Symbol und Farbe laut Server, wenn die Wahl von hier bleibt und noch hochgeht.
        var serverStyles: [String: SyncRow] = [:]
        let habitDates = table == .habits ? try SyncLocalStore.habitChangeDates(in: context) : [:]

        for row in rows {
            guard let id = row.string("id")?.lowercased() else { continue }
            let key = SyncState.key(table, id)
            let isOwnUncheck = state.sentUnchecks.remove(key) != nil

            if row.isDeleted {
                if table == .habits, local[id] != nil, !state.ignored.contains(key),
                   !state.habitsReported || state.fingerprints[key] == nil {
                    // Hat dieses Gerät sie noch nicht gemeldet, liegt sie vielleicht
                    // nur noch hier: Sie bleibt und geht wie eine neue hoch.
                    state.fingerprints[key] = nil
                    keptHabits.insert(key)
                    continue
                }
                if table == .habitCompletions, local[id] != nil, let habit = row.uuid("habit_id"),
                   keptHabits.contains(SyncState.key(.habits, SyncFormat.key(habit))) {
                    // Mit ihr gelöscht, nicht zurückgenommen.
                    state.fingerprints[key] = nil
                    state.forgetParents(of: table, id: id)
                    continue
                }
                // Auf einem anderen Gerät zurückgenommen: Heute hakt die Health-Automatik
                // auch hier nicht mehr ab, und ihr eigener Haken weicht. Von Hand
                // Abgehaktes, das der Server noch nicht kennt, gilt (unten).
                var yields = false
                if table == .habitCompletions, !isOwnUncheck, !state.ignored.contains(key) {
                    let isUnknown = local[id] != nil && state.fingerprints[key] == nil
                    yields = try SyncLocalStore.noteRemoteUncheck(row, onlyIfAutoChecked: isUnknown, in: context)
                }
                // Feste ID (Bucheintrag, Abschluss), hier neu oder wieder angelegt, ohne dass
                // dieses Gerät die Zeile auf dem Server als gültig kannte: Das
                // gilt, auch gegen die eigene Löschung, die gerade zurückkommt.
                // Es geht danach wieder hoch.
                if !yields, table.isRevivable, local[id] != nil, state.fingerprints[key] == nil, !state.ignored.contains(key) {
                    state.forgetParents(of: table, id: id)
                    state.householdOf[key] = nil
                    continue
                }
                if local[id] != nil { toRemove.append(id) }
                state.fingerprints[key] = nil
                state.forgetParents(of: table, id: id)
                state.householdOf[key] = nil
                state.ignored.remove(key)
                deletedRemotely.insert(key)
                continue
            }

            var known = state.fingerprints[key]
            if table == .habits, let current = local[id].map(SyncFingerprint.of), current != known,
               !state.ignored.contains(key), let there = SyncLocalStore.habitChangeDate(of: row), let here = habitDates[id] {
                // Hier und woanders geändert: Die neuere Änderung gilt.
                // Steht dort noch, was dieses Gerät schon kennt, gibt es nichts abzuwägen.
                let onServer = SyncLocalStore.habitFingerprint(of: row)
                if onServer != current, onServer == known || here > there {
                    state.fingerprints[key] = onServer
                    state.householdOf[key] = household
                    continue
                }
                known = nil
            }
            if let current = local[id] {
                // Hier geändert, noch nicht hochgeladen: der lokale Stand gewinnt.
                if let known, SyncFingerprint.of(current) != known {
                    if state.pendingStyleMerge.remove(key) != nil {
                        // Hier wurden nur Symbol oder Farbe gewählt: Alles andere kommt vom Server.
                        if SyncFingerprint.of(SyncLocalStore.withoutStyle(current, in: table)) == known {
                            toApply.append(SyncLocalStore.keepingStyle(of: current, in: row, table: table))
                            applied[id] = SyncFingerprint.of(current)
                            serverStyles[id] = row
                            continue
                        }
                        try SyncLocalStore.applyStyle(row, to: table, in: context)
                    }
                    // Vor dem Umstieg geändert: Die Punkte-Spalten kennt nur der Server.
                    if state.pendingPointsMerge.remove(key) != nil {
                        try SyncLocalStore.applyPoints(row, to: table, in: context)
                    }
                    if state.pendingWeekdaysMerge.remove(key) != nil {
                        try SyncLocalStore.applyWeekdays(row, to: table, in: context)
                    }
                    if state.pendingTimesMerge.remove(key) != nil {
                        try SyncLocalStore.applyTimes(row, to: table, in: context)
                    }
                    if state.pendingOnDemandMerge.remove(key) != nil {
                        try SyncLocalStore.applyOnDemand(row, to: table, in: context)
                    }
                    if state.pendingOnceMerge.remove(key) != nil {
                        try SyncLocalStore.applyOnce(row, to: table, in: context)
                    }
                    continue
                }
            } else if known != nil {
                // Hier gelöscht, noch nicht gemeldet: das Löschen gewinnt.
                continue
            }
            // Ab jetzt ist die Wahl der anderen hier bekannt.
            state.pendingStyleMerge.remove(key)
            toApply.append(row)
            applied[id] = local[id].map(SyncFingerprint.of) ?? ""
        }

        let changedLocally = try SyncLocalStore.apply(toApply, to: table, in: context)
        try SyncLocalStore.delete(ids: toRemove, from: table, in: context)
        report.removedLocally += toRemove.count
        try context.save()

        // Fingerabdruck des Stands, wie er jetzt lokal liegt. Hat das Übernehmen
        // nichts geändert (die eigenen Zeilen kamen zurück), ist das der Stand
        // von vorhin; das erneute Lesen aller Zeilen entfällt.
        if changedLocally?.isEmpty != true {
            local = try SyncLocalStore.rows(of: table, in: context, format: state.format)
        }
        // Was der Server selbst führt, ist in keiner anderen Gewohnheit aufgegangen.
        if table == .habits { HabitMergeAliases.forget(Set(applied.keys), in: defaults) }
        var changed = !toRemove.isEmpty
        for (id, before) in applied {
            guard let row = local[id] else { continue }
            let after = SyncFingerprint.of(row)
            let key = SyncState.key(table, id)
            state.fingerprints[key] = serverStyles[id].map {
                SyncFingerprint.of(SyncLocalStore.withStyle(of: $0, in: row, table: table))
            } ?? after
            state.householdOf[key] = household
            state.ignored.remove(key)
            state.rememberParents(of: table, id: id, row: row)
            // Die eigenen Änderungen kommen noch einmal zurück: sie zählen nicht.
            if after != before {
                report.received += 1
                changed = true
            }
        }
        return changed
    }

    // MARK: - Hochladen

    @MainActor
    private func upload(
        household: String?, state: inout SyncState, context: ModelContext, report: inout SyncReport,
        deletedRemotely: Set<String>, force: Bool
    ) async throws {
        // Alle lokalen Zeilen, auch die anderer Bereiche: ob eine Liste noch da
        // ist, hängt nicht vom Bereich ab. Hochgeladen wird nur der eigene Bereich,
        // und nur Tabellen, die der Server kennt.
        let tables = state.syncedGroups(household: household).flatMap(\.tables)
        var localByTable: [SyncTable: [String: SyncRow]] = [:]
        for table in tables {
            localByTable[table] = try SyncLocalStore.rows(of: table, in: context, format: state.format)
        }
        // Im selben Moment wie die Zeilen: Was während des Hochladens geändert
        // wird, gehört zur nächsten Fassung.
        let habitDates = tables.contains(.habits) ? try SyncLocalStore.habitChangeDates(in: context) : [:]
        let recipeHouseholds = Self.recipeHouseholds(entries: localByTable[.recipeBookEntries] ?? [:], state: state)
        func inScope(_ table: SyncTable, _ id: String, _ row: SyncRow) -> Bool {
            self.household(of: table, id: id, row: row, state: state, recipeHouseholds: recipeHouseholds) == household
        }

        // Fremdes, das nicht mehr da ist, muss nicht mehr gemerkt werden.
        // Tabellen, die gerade nicht abgeglichen werden, bleiben, wie sie sind.
        state.ignored = state.ignored.filter { key in
            guard let table = tables.first(where: { key.hasPrefix("\($0.rawValue)/") }) else { return true }
            return localByTable[table]?[String(key.dropFirst(table.rawValue.count + 1))] != nil
        }

        // Schutz: nicht viele Einträge auf einmal auf dem Server löschen.
        // Einträge, die mit einem ihrer Eltern (der Liste) weggehen, zählen nicht mit.
        var deletions: [SyncTable: [String]] = [:]
        var known = 0
        var counted = 0
        for table in tables {
            let prefix = "\(table.rawValue)/"
            let ids = state.fingerprints.keys.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
                .filter { state.householdOf[SyncState.key(table, $0)] == household }
            let gone = ids.filter { localByTable[table]?[$0] == nil }
            deletions[table] = gone
            let goneWithParent = gone.filter { id in
                state.rememberedParents(of: table, id: id).contains { parent in
                    localByTable[parent.table]?[parent.id] == nil
                        // Eine Gewohnheit hat oft Hunderte Abschlüsse: Sie zählen auch
                        // dann nicht, wenn die Löschung der Gewohnheit vom Server kam.
                        && (table.group == .habits
                            || state.fingerprints[SyncState.key(parent.table, parent.id)] != nil)
                }
            }
            known += ids.count - goneWithParent.count
            counted += gone.count - goneWithParent.count
        }
        if !force, counted > deletionLimit, counted * 2 > known {
            throw SyncError.tooManyDeletions(count: counted)
        }

        // Was hier bleiben muss, zählt neu für diesen Bereich.
        let scopeKey = household ?? SyncState.personalScope
        state.keptLocal = state.keptLocal.filter { !$0.key.hasPrefix("\(scopeKey)/") }

        for table in tables {
            let local = localByTable[table] ?? [:]

            var changed: [(id: String, row: SyncRow, fingerprint: String)] = []
            for (id, row) in local {
                let key = SyncState.key(table, id)
                if deletedRemotely.contains(key) || state.ignored.contains(key) { continue }
                if !inScope(table, id, row) { continue }
                // Ohne seine Eltern im selben Bereich lässt der Server den Eintrag
                // nicht zu; er bleibt hier.
                if !parentsAllowUpload(table: table, row: row, household: household, localByTable: localByTable,
                                       state: state) { continue }
                // Was die Datenbank ablehnen würde, hielte den ganzen Abgleich an; es bleibt hier.
                if table == .todoTasks, !TodoRecurrenceRules.isValidTaskRow(row) { continue }
                if !RecipeSyncRules.isValid(row, in: table) {
                    state.keptLocal[SyncKeptLocal.key(scope: scopeKey, table: table, reason: .invalid), default: 0] += 1
                    continue
                }
                let fingerprint = SyncFingerprint.of(row)
                guard state.fingerprints[key] != fingerprint else { continue }
                if !HabitSyncRules.isValid(row, in: table) {
                    state.keptLocal[SyncKeptLocal.key(scope: scopeKey, table: table, reason: .invalid), default: 0] += 1
                    continue
                }
                changed.append((id, row, fingerprint))
            }
            changed.sort { $0.id < $1.id }
            if let limit = table.rowLimit {
                let all = changed.count
                changed = withinLimit(changed, limit: limit, table: table, household: household, state: state)
                if changed.count < all {
                    state.keptLocal[SyncKeptLocal.key(scope: scopeKey, table: table, reason: .limit)] = all - changed.count
                }
            }

            // Was der Server von hier noch nicht kennt, gilt dort, auch wenn ein anderes
            // Gerät es inzwischen gelöscht hat. Eigene Übertragung: Fehlt eine Spalte nur in
            // einzelnen Zeilen, setzt der Server sie dort auf null.
            let unreported = table == .habits
                ? Set(changed.map(\.id).filter { !state.habitsReported || state.fingerprints[SyncState.key(table, $0)] == nil }) : []
            let batches = [changed.filter { !unreported.contains($0.id) }, changed.filter { unreported.contains($0.id) }]
                .flatMap { rows in
                    stride(from: 0, to: rows.count, by: 200).map { Array(rows[$0 ..< min($0 + 200, rows.count)]) }
                }
            for batch in batches {
                // Im Haushalt trägt jede Zeile den Haushalt mit (der Server braucht ihn beim Anlegen).
                let payload = batch.map { item -> SyncRow in
                    var row = item.row
                    if let household { row["household_id"] = .string(household) }
                    // Gilt wieder, falls der Server die Zeile als gelöscht kennt
                    // (Rezept wieder ins Buch gelegt, Tag wieder abgehakt).
                    if table.isRevivable || unreported.contains(item.id) { row["deleted_at"] = .null }
                    if table == .habits { row["changed_at"] = habitDates[item.id].map(SyncFormat.timestamp) ?? .null }
                    if table.group == .habits { row["sync_epoch"] = habitEpoch.map(SyncValue.int) ?? .null }
                    return row
                }
                try await backend.upsert(payload, into: table)
                for item in batch {
                    let key = SyncState.key(table, item.id)
                    state.fingerprints[key] = item.fingerprint
                    state.householdOf[key] = household
                    state.rememberParents(of: table, id: item.id, row: item.row)
                }
                report.uploaded += batch.count
                try store.save(state)
            }

            // Eine Gewohnheit erst nach ihren Haken (unten).
            if table != .habits {
                try await sendDeletions(deletions[table] ?? [], of: table, state: &state, report: &report)
            }
        }
        // Bräche es zwischen beiden ab und gälte die Gewohnheit durch ein anderes
        // Gerät wieder, löschte dieses später ihre Haken.
        try await sendDeletions(deletions[.habits] ?? [], of: .habits, state: &state, report: &report)
    }

    @MainActor
    private func sendDeletions(
        _ ids: [String], of table: SyncTable, state: inout SyncState, report: inout SyncReport
    ) async throws {
        guard !ids.isEmpty else { return }
        if table == .habitCompletions {
            // Vorher: Auch wenn nur die Antwort verloren geht, war es dieses Gerät.
            state.sentUnchecks.formUnion(ids.map { SyncState.key(table, $0) })
            try store.save(state)
        }
        try await backend.markDeleted(ids, in: table, habitEpoch: table.group == .habits ? habitEpoch : nil)
        for id in ids {
            state.fingerprints[SyncState.key(table, id)] = nil
            state.forgetParents(of: table, id: id)
            state.householdOf[SyncState.key(table, id)] = nil
        }
        report.deletedOnServer += ids.count
        try store.save(state)
    }

    /// Neue Zeilen nur, solange der Bereich auf dem Server unter der Grenze
    /// bleibt; weitere bleiben hier. Änderungen bekannter Zeilen gehen immer.
    private func withinLimit(
        _ changed: [(id: String, row: SyncRow, fingerprint: String)], limit: Int, table: SyncTable,
        household: String?, state: SyncState
    ) -> [(id: String, row: SyncRow, fingerprint: String)] {
        let prefix = "\(table.rawValue)/"
        let known = state.fingerprints.keys.filter { $0.hasPrefix(prefix) && state.householdOf[$0] == household }.count
        var free = max(0, limit - known)
        return changed.filter { item in
            guard state.fingerprints[SyncState.key(table, item.id)] == nil else { return true }
            guard free > 0 else { return false }
            free -= 1
            return true
        }
    }

    /// Ob ein Eintrag hochgehen darf: Jedes Elternteil liegt hier vor, ist auf
    /// dem Server (Eltern gehen im selben Lauf vorher hoch), gehört keinem
    /// anderen Konto und liegt im selben Bereich. Sonst bliebe der Eintrag
    /// beim Server hängen und hielte den ganzen Abgleich an.
    private func parentsAllowUpload(
        table: SyncTable, row: SyncRow, household: String?, localByTable: [SyncTable: [String: SyncRow]],
        state: SyncState
    ) -> Bool {
        for parent in table.parents {
            guard let parentID = row.uuid(parent.column).map(SyncFormat.key) else { continue }
            let key = SyncState.key(parent.table, parentID)
            guard localByTable[parent.table]?[parentID] != nil, !state.ignored.contains(key),
                  state.fingerprints[key] != nil else { return false }
            // Ohne Haushalt ist ein Elternteil persönlich, auch ein neues.
            if state.householdOf[key] != household { return false }
        }
        return true
    }
}
