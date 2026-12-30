import Foundation
import SwiftData

/// Die abgeglichenen Tabellen, Listen vor ihren Einträgen, Rezepte und
/// Bücher vor den Bucheinträgen, Gewohnheiten vor ihren Abschlüssen.
enum SyncTable: String, CaseIterable, Codable {
    case shoppingLists = "shopping_lists"
    case shoppingItems = "shopping_list_items"
    case shoppingHistory = "shopping_list_history"
    case todoLists = "todo_lists"
    case todoTasks = "todo_tasks"
    case recipes = "recipes"
    case recipeBooks = "recipe_books"
    case recipeBookEntries = "recipe_book_entries"
    case habits = "habits"
    case habitCompletions = "habit_completions"

    /// Wovon ein Eintrag abhängt (die Liste, zu der er gehört); Listen haben
    /// keine Eltern. Ein Eintrag geht erst hoch, wenn alle Eltern da sind, und
    /// geht mit jedem von ihnen weg. Das erste bestimmt, in welchem Bereich
    /// ein neuer Eintrag liegt.
    var parents: [SyncParent] {
        switch self {
        case .shoppingItems, .shoppingHistory: [SyncParent(column: "list_id", table: .shoppingLists)]
        case .todoTasks: [SyncParent(column: "list_id", table: .todoLists)]
        // Ein Bucheintrag liegt dort, wo sein Buch liegt.
        case .recipeBookEntries: [SyncParent(column: "book_id", table: .recipeBooks),
                                  SyncParent(column: "recipe_id", table: .recipes)]
        case .habitCompletions: [SyncParent(column: "habit_id", table: .habits)]
        case .shoppingLists, .todoLists, .recipes, .recipeBooks, .habits: []
        }
    }

    /// Tabellen einer Gruppe teilen einen Zählerstand (`SyncState`).
    var group: SyncTableGroup {
        switch self {
        case .shoppingLists, .shoppingItems, .shoppingHistory, .todoLists, .todoTasks: .lists
        case .recipes, .recipeBooks, .recipeBookEntries: .recipes
        case .habits, .habitCompletions: .habits
        }
    }

    /// Höchstens so viele lebende Zeilen je Bereich nimmt der Server an
    /// (`within_limit`). Weitere neue bleiben hier, statt den Abgleich anzuhalten.
    var rowLimit: Int? {
        switch self {
        case .recipes: 5000
        case .recipeBooks: 200
        case .habits: 500
        default: nil
        }
    }

    /// Ob ein Gerät eine auf dem Server gelöschte Zeile wieder anlegen darf
    /// (`stamp_change('revivable')`). Bucheinträge haben eine feste ID aus Buch
    /// und Rezept: Kommt ein Rezept wieder in ein Buch, ist es dieselbe Zeile.
    /// Ebenso ein Abschluss, zurückgenommen und wieder abgehakt. Gewohnheiten nur,
    /// solange das Gerät sie noch nicht gemeldet hat (`SyncState.habitsReported`).
    var isRevivable: Bool {
        self == .recipeBookEntries || self == .habitCompletions
    }
}

/// Ein Elternteil eines Eintrags: die Spalte mit seiner ID und seine Tabelle.
struct SyncParent: Equatable {
    let column: String
    let table: SyncTable
}

/// Tabellen, die zusammen dazukamen und deshalb einen eigenen Zählerstand
/// haben. Der Änderungszähler gilt für alle Tabellen eines Bereichs: Ein
/// Gerät, das ihn schon weitergezählt hat, bevor es eine Gruppe kannte, lädt
/// deren Zeilen mit eigenem Zählerstand (Start bei 0) trotzdem vollständig,
/// ohne alles andere neu zu laden.
enum SyncTableGroup: String, CaseIterable, Codable {
    /// Einkaufs- und Aufgabenlisten (Stufe 1); ihr Stand steht in
    /// `SyncState.cursor` und `householdCursors`.
    case lists
    /// Rezepte und Rezeptbücher, nur wenn der Server sie kennt.
    case recipes
    /// Gewohnheiten und Abschlüsse, nur persönlich, nur wenn der Server sie
    /// kennt und die Person zugestimmt hat (`HabitSyncConsent`).
    case habits

    /// Gruppen, die nur im persönlichen Bereich laufen, nie in den
    /// Haushalts-Durchläufen (Gewohnheiten und Einstellungen, #27). Ihre
    /// Zeilen gehören der Person; das Verlassen eines Haushalts berührt sie nicht.
    var isPersonalOnly: Bool {
        switch self {
        case .lists, .recipes: false
        case .habits: true
        }
    }

    /// Die Tabellen der Gruppe in der Reihenfolge des Abgleichs.
    var tables: [SyncTable] {
        SyncTable.allCases.filter { $0.group == self }
    }
}

/// Liest und schreibt die Modelle in SwiftData als Zeilen.
enum SyncLocalStore {
    /// Spalten der Haushaltspunkte (#185). Ein Server ohne diese Spalten bekommt
    /// sie nicht, und die Fingerabdrücke enthalten sie dann auch nicht.
    nonisolated static let pointsColumns: [SyncTable: Set<String>] = [
        .todoLists: ["counts_points"],
        .todoTasks: ["recurrence", "interval_days", "weekday", "points", "next_due", "reminder_minutes"],
    ]

    /// Spalte der mehreren Wochentage. Ein Server ohne sie bekommt sie nicht,
    /// und die Fingerabdrücke enthalten sie dann auch nicht.
    nonisolated static let weekdaysColumns: [SyncTable: Set<String>] = [
        .todoTasks: ["weekdays"],
    ]

    /// Spalte der Anzahl je Woche oder Monat. Ein Server ohne sie bekommt sie
    /// nicht, und die Fingerabdrücke enthalten sie dann auch nicht.
    nonisolated static let timesColumns: [SyncTable: Set<String>] = [
        .todoTasks: ["times_per_period"],
    ]

    /// Spalte des Abstands bei „bei Bedarf“. Ein Server ohne sie bekommt sie
    /// nicht, und die Fingerabdrücke enthalten sie dann auch nicht.
    nonisolated static let onDemandColumns: [SyncTable: Set<String>] = [
        .todoTasks: ["cooldown_minutes"],
    ]

    /// Kennzeichen „einmalig“. Ein Server ohne die Spalte bekommt sie nicht,
    /// und die Fingerabdrücke enthalten sie dann auch nicht.
    nonisolated static let onceColumns: [SyncTable: Set<String>] = [
        .todoTasks: ["once"],
    ]

    /// Symbol und Farbe einer Aufgabe. Ein Server ohne die Spalten bekommt sie
    /// nicht, und die Fingerabdrücke enthalten sie dann auch nicht.
    nonisolated static let styleColumns: [SyncTable: Set<String>] = [
        .todoTasks: ["symbol_name", "color_name"],
    ]

    /// Die Zeile mit genau den Spalten, die zu einem Stand der Fingerabdrücke
    /// gehören (`SyncState.format`): 0 ohne Haushaltspunkte, 1 mit ihnen, 2
    /// dazu mit den mehreren Wochentagen, 3 dazu mit der Anzahl je Zeitraum,
    /// 4 dazu mit dem Abstand bei „bei Bedarf“, 5 dazu mit dem Kennzeichen
    /// „einmalig“, 6 dazu mit Symbol und Farbe.
    nonisolated static func row(_ row: SyncRow, in table: SyncTable, format: Int) -> SyncRow {
        var hidden = Set<String>()
        if format < 1 { hidden.formUnion(pointsColumns[table] ?? []) }
        if format < 2 { hidden.formUnion(weekdaysColumns[table] ?? []) }
        if format < 3 { hidden.formUnion(timesColumns[table] ?? []) }
        if format < 4 { hidden.formUnion(onDemandColumns[table] ?? []) }
        if format < 5 { hidden.formUnion(onceColumns[table] ?? []) }
        if format < 6 { hidden.formUnion(styleColumns[table] ?? []) }
        return hidden.isEmpty ? row : row.filter { !hidden.contains($0.key) }
    }

    /// Alle lokalen Zeilen einer Tabelle nach ID (kleingeschrieben), mit den
    /// Spalten des Stands `format` (siehe `row(_:in:format:)`).
    static func rows(of table: SyncTable, in context: ModelContext, format: Int) throws -> [String: SyncRow] {
        let rows = try rows(of: table, in: context)
        return format >= SyncState.currentFormat ? rows : rows.mapValues { row($0, in: table, format: format) }
    }

    /// Alle lokalen Zeilen einer Tabelle nach ID (kleingeschrieben).
    static func rows(of table: SyncTable, in context: ModelContext) throws -> [String: SyncRow] {
        var result: [String: SyncRow] = [:]
        switch table {
        case .shoppingLists:
            for model in try context.fetch(FetchDescriptor<ShoppingList>()) {
                result[SyncFormat.key(model.id)] = [
                    "id": SyncFormat.value(model.id),
                    "name": SyncFormat.value(model.name),
                    "is_archived": SyncFormat.value(model.isArchived),
                    "created_at": SyncFormat.timestamp(model.createdAt),
                ]
            }
        case .shoppingItems:
            for model in try context.fetch(FetchDescriptor<ShoppingListItem>()) {
                result[SyncFormat.key(model.id)] = [
                    "id": SyncFormat.value(model.id),
                    "list_id": SyncFormat.value(model.listID),
                    "name": SyncFormat.value(model.name),
                    "quantity": SyncFormat.value(model.quantity),
                    "unit": SyncFormat.value(model.unit),
                    "note": SyncFormat.value(model.note),
                    "category": SyncFormat.value(model.categoryRawValue),
                    "is_completed": SyncFormat.value(model.isCompleted),
                    "completed_at": SyncFormat.value(model.completedAt),
                    "sort_order": SyncFormat.value(model.sortOrder),
                    "created_at": SyncFormat.timestamp(model.createdAt),
                ]
            }
        case .shoppingHistory:
            for model in try context.fetch(FetchDescriptor<ShoppingListItemHistory>()) {
                result[SyncFormat.key(model.id)] = [
                    "id": SyncFormat.value(model.id),
                    "list_id": SyncFormat.value(model.listID),
                    "name": SyncFormat.value(model.name),
                    "category": SyncFormat.value(model.categoryRawValue),
                    "is_staple": SyncFormat.value(model.isStaple),
                    "staple_quantity": SyncFormat.value(model.stapleQuantity),
                    "staple_unit": SyncFormat.value(model.stapleUnit),
                    "last_used_at": SyncFormat.timestamp(model.lastUsedAt),
                    "created_at": SyncFormat.timestamp(model.createdAt),
                ]
            }
        case .todoLists:
            for model in try context.fetch(FetchDescriptor<TodoList>()) {
                result[SyncFormat.key(model.id)] = [
                    "id": SyncFormat.value(model.id),
                    "name": SyncFormat.value(model.name),
                    "is_archived": SyncFormat.value(model.isArchived),
                    "created_at": SyncFormat.timestamp(model.createdAt),
                    "counts_points": SyncFormat.value(model.countsPoints),
                ]
            }
        case .todoTasks:
            for model in try context.fetch(FetchDescriptor<TodoTask>()) {
                result[SyncFormat.key(model.id)] = [
                    "id": SyncFormat.value(model.id),
                    "list_id": SyncFormat.value(model.listID),
                    "title": SyncFormat.value(model.title),
                    "note": SyncFormat.value(model.note),
                    "due_date": SyncFormat.value(model.dueDate),
                    "priority": SyncFormat.value(model.priority),
                    "sort_order": SyncFormat.value(model.sortOrder),
                    "is_completed": SyncFormat.value(model.isCompleted),
                    "completed_at": SyncFormat.value(model.completedAt),
                    "created_at": SyncFormat.timestamp(model.createdAt),
                    "recurrence": SyncFormat.value(model.recurrenceRawValue),
                    "interval_days": SyncFormat.value(model.intervalDays),
                    "weekday": model.weekday.map(SyncFormat.value) ?? .null,
                    "weekdays": model.weekdays == 0 ? .null : SyncFormat.value(model.weekdays),
                    "times_per_period": model.times == 0 ? .null : SyncFormat.value(model.times),
                    // Fest, solange die Art „bei Bedarf“ ist; sonst leer. Die
                    // App hat dafür kein eigenes Feld.
                    "cooldown_minutes": model.recurrence == .onDemand
                        ? SyncFormat.value(TodoRecurrence.cooldownMinutes) : .null,
                    // Ebenso: true, solange die Art „einmalig“ ist; sonst leer.
                    "once": model.recurrence == .once ? SyncFormat.value(true) : .null,
                    "points": SyncFormat.value(model.points),
                    "next_due": model.nextDue.map(SyncFormat.value) ?? .null,
                    "reminder_minutes": model.reminderMinutes.map(SyncFormat.value) ?? .null,
                    "symbol_name": SyncFormat.value(model.symbolName),
                    "color_name": SyncFormat.value(model.colorName),
                ]
            }
        case .recipes, .recipeBooks, .recipeBookEntries:
            return try recipeRows(of: table, in: context)
        case .habits, .habitCompletions:
            return try habitRows(of: table, in: context)
        }
        return result
    }

    /// Legt die Zeilen an oder überschreibt den lokalen Stand mit ihnen.
    /// Liefert die IDs der Zeilen, die sich dabei geändert haben, oder nil,
    /// wenn die Tabelle das nicht verfolgt.
    @discardableResult
    static func apply(_ rows: [SyncRow], to table: SyncTable, in context: ModelContext) throws -> Set<String>? {
        guard !rows.isEmpty else { return [] }
        switch table {
        case .recipes, .recipeBooks, .recipeBookEntries:
            return try applyRecipeRows(rows, to: table, in: context)
        case .habits, .habitCompletions:
            return try applyHabitRows(rows, to: table, in: context)
        default:
            for row in rows { try apply(row, to: table, in: context) }
            return nil
        }
    }

    /// Legt die Zeile an oder überschreibt den lokalen Stand mit ihr.
    static func apply(_ row: SyncRow, to table: SyncTable, in context: ModelContext) throws {
        guard let id = row.uuid("id") else { return }
        let created = SyncFormat.date(fromTimestamp: row.string("created_at")) ?? .now
        let updated = SyncFormat.date(fromTimestamp: row.string("updated_at")) ?? .now
        let completedAt = SyncFormat.date(fromTimestamp: row.string("completed_at"))

        switch table {
        case .shoppingLists:
            let model = try context.fetch(FetchDescriptor<ShoppingList>(predicate: #Predicate { $0.id == id })).first
                ?? insert(ShoppingList(name: ""), into: context) { $0.id = id }
            model.name = row.string("name") ?? ""
            model.isArchived = row.bool("is_archived") ?? false
            model.createdAt = created
            model.updatedAt = updated
        case .shoppingItems:
            let model = try context.fetch(FetchDescriptor<ShoppingListItem>(predicate: #Predicate { $0.id == id })).first
                ?? insert(ShoppingListItem(listID: UUID(), name: ""), into: context) { $0.id = id }
            model.listID = row.uuid("list_id") ?? model.listID
            model.name = row.string("name") ?? ""
            model.quantity = row.double("quantity") ?? 1
            model.unit = row.string("unit") ?? "Stück"
            model.note = row.string("note") ?? ""
            model.categoryRawValue = row.string("category") ?? ""
            model.isCompleted = row.bool("is_completed") ?? false
            model.completedAt = completedAt
            model.sortOrder = row.int("sort_order") ?? 0
            model.createdAt = created
            model.updatedAt = updated
        case .shoppingHistory:
            let model = try context.fetch(FetchDescriptor<ShoppingListItemHistory>(predicate: #Predicate { $0.id == id })).first
                ?? insert(ShoppingListItemHistory(listID: UUID(), name: ""), into: context) { $0.id = id }
            model.listID = row.uuid("list_id") ?? model.listID
            model.name = row.string("name") ?? ""
            model.categoryRawValue = row.string("category") ?? ""
            model.isStaple = row.bool("is_staple") ?? false
            model.stapleQuantity = row.double("staple_quantity") ?? 1
            model.stapleUnit = row.string("staple_unit") ?? "Stück"
            model.lastUsedAt = SyncFormat.date(fromTimestamp: row.string("last_used_at")) ?? created
            model.createdAt = created
            model.updatedAt = updated
        case .todoLists:
            let model = try context.fetch(FetchDescriptor<TodoList>(predicate: #Predicate { $0.id == id })).first
                ?? insert(TodoList(name: ""), into: context) { $0.id = id }
            model.name = row.string("name") ?? ""
            model.isArchived = row.bool("is_archived") ?? false
            model.createdAt = created
            model.updatedAt = updated
            applyPoints(row, to: model)
        case .todoTasks:
            let model = try context.fetch(FetchDescriptor<TodoTask>(predicate: #Predicate { $0.id == id })).first
                ?? insert(TodoTask(listID: UUID(), title: ""), into: context) { $0.id = id }
            model.listID = row.uuid("list_id") ?? model.listID
            model.title = row.string("title") ?? ""
            model.note = row.string("note") ?? ""
            model.dueDate = SyncFormat.date(fromTimestamp: row.string("due_date"))
            model.priority = row.int("priority") ?? 1
            model.sortOrder = row.int("sort_order") ?? 0
            model.isCompleted = row.bool("is_completed") ?? false
            model.completedAt = completedAt
            model.createdAt = created
            model.updatedAt = updated
            applyPoints(row, to: model)
            // Ein Server ohne die Spalten ändert die Wahl hier nicht.
            if row["symbol_name"] != nil { model.symbolName = row.string("symbol_name") ?? "" }
            if row["color_name"] != nil { model.colorName = row.string("color_name") ?? "" }
        case .recipes, .recipeBooks, .recipeBookEntries:
            try applyRecipeRows([row], to: table, in: context)
        case .habits, .habitCompletions:
            try applyHabitRows([row], to: table, in: context)
        }
    }

    /// Übernimmt nur die Spalten der Haushaltspunkte, und nur die, die in der
    /// Zeile stehen: Ein Server ohne diese Spalten ändert lokal nichts daran.
    static func applyPoints(_ row: SyncRow, to table: SyncTable, in context: ModelContext) throws {
        guard let id = row.uuid("id") else { return }
        switch table {
        case .todoLists:
            if let model = try context.fetch(FetchDescriptor<TodoList>(predicate: #Predicate { $0.id == id })).first {
                applyPoints(row, to: model)
            }
        case .todoTasks:
            if let model = try context.fetch(FetchDescriptor<TodoTask>(predicate: #Predicate { $0.id == id })).first {
                applyPoints(row, to: model)
            }
        default: break
        }
    }

    private static func applyPoints(_ row: SyncRow, to model: TodoList) {
        if row["counts_points"] != nil { model.countsPoints = row.bool("counts_points") ?? false }
    }

    private static func applyPoints(_ row: SyncRow, to model: TodoTask) {
        if row["recurrence"] != nil { model.recurrenceRawValue = row.string("recurrence") ?? "none" }
        if row["interval_days"] != nil { model.intervalDays = row.int("interval_days") ?? 1 }
        if row["weekday"] != nil { model.weekday = row.int("weekday") }
        if row["weekdays"] != nil {
            model.weekdaysMask = row.int("weekdays") ?? 0
        } else if row["weekday"] != nil {
            // Server ohne mehrere Wochentage: Es gilt nur der eine Tag.
            model.weekdaysMask = 0
        }
        if row["times_per_period"] != nil { model.timesPerPeriod = row.int("times_per_period") ?? 0 }
        if row["points"] != nil { model.points = row.int("points") ?? 1 }
        if row["next_due"] != nil { model.nextDue = row.string("next_due") }
        if row["reminder_minutes"] != nil { model.reminderMinutes = row.int("reminder_minutes") }
    }

    /// Für Zeilen, die beim Umstieg auf die mehreren Wochentage hier geändert
    /// und noch nicht hochgeladen waren: Liegt der Wochentag von hier in der
    /// Auswahl des Servers, gilt die Auswahl des Servers (hier wurde dann etwas
    /// anderes geändert). Sonst wurde der Tag hier geändert, und wie auf dem
    /// Server gilt nur noch dieser eine Tag.
    static func applyWeekdays(_ row: SyncRow, to table: SyncTable, in context: ModelContext) throws {
        guard table == .todoTasks, row["weekdays"] != nil, let id = row.uuid("id"),
              let model = try context.fetch(FetchDescriptor<TodoTask>(predicate: #Predicate { $0.id == id })).first
        else { return }
        let serverDays = row.int("weekdays") ?? 0
        let keepsServerDays = model.recurrence == .weekly && row.string("recurrence") == TodoRecurrence.weekly.rawValue
            && WeekdayMask.isValid(serverDays) && model.weekday.map { WeekdayMask.contains(serverDays, $0) } == true
        if keepsServerDays {
            model.weekdaysMask = serverDays
            model.weekday = WeekdayMask.first(serverDays)
        } else {
            model.weekdaysMask = 0
        }
    }

    /// Für Zeilen, die beim Umstieg auf die Anzahl je Zeitraum hier geändert
    /// und noch nicht hochgeladen waren: Hat die Aufgabe auf dem Server eine
    /// Anzahl, gilt ihr Plan wie auf dem Server (`keep_count_plan`): Die App
    /// kannte die Art bis eben nicht und hat hier etwas anderes geändert. Titel,
    /// Notiz und Punkte von hier bleiben.
    static func applyTimes(_ row: SyncRow, to table: SyncTable, in context: ModelContext) throws {
        guard table == .todoTasks, let times = row.int("times_per_period"),
              let recurrence = row.string("recurrence").flatMap(TodoRecurrence.init(rawValue:)), recurrence.isCount,
              let id = row.uuid("id"),
              let model = try context.fetch(FetchDescriptor<TodoTask>(predicate: #Predicate { $0.id == id })).first
        else { return }
        model.recurrence = recurrence
        model.timesPerPeriod = times
        model.weekday = nil
        model.weekdaysMask = 0
        if row["interval_days"] != nil { model.intervalDays = row.int("interval_days") ?? 1 }
        if row["next_due"] != nil { model.nextDue = row.string("next_due") }
        if row["reminder_minutes"] != nil { model.reminderMinutes = row.int("reminder_minutes") }
        model.dueDate = nil
        model.isCompleted = false
        model.completedAt = nil
    }

    /// Für Zeilen, die beim Umstieg auf „bei Bedarf“ hier geändert und noch
    /// nicht hochgeladen waren: Ist die Aufgabe auf dem Server „bei Bedarf“,
    /// gilt ihr Plan wie auf dem Server (`keep_on_demand_plan`): Die App bot die
    /// Art bis eben nicht an und hat hier etwas anderes geändert. Titel, Notiz
    /// und Punkte von hier bleiben.
    static func applyOnDemand(_ row: SyncRow, to table: SyncTable, in context: ModelContext) throws {
        guard table == .todoTasks, row.string("recurrence") == TodoRecurrence.onDemand.rawValue,
              let id = row.uuid("id"),
              let model = try context.fetch(FetchDescriptor<TodoTask>(predicate: #Predicate { $0.id == id })).first
        else { return }
        model.recurrence = .onDemand
        model.timesPerPeriod = 0
        model.weekday = nil
        model.weekdaysMask = 0
        if row["interval_days"] != nil { model.intervalDays = row.int("interval_days") ?? 1 }
        if row["next_due"] != nil { model.nextDue = row.string("next_due") }
        model.reminderMinutes = nil
        model.dueDate = nil
        model.isCompleted = false
        model.completedAt = nil
    }

    /// Für Zeilen, die beim Umstieg auf „einmalig“ hier geändert und noch
    /// nicht hochgeladen waren: Ist die Aufgabe auf dem Server „einmalig“, gilt
    /// ihr Plan wie auf dem Server (`keep_once_plan`), auch ob sie erledigt ist.
    /// Titel, Notiz, Datum und Punkte von hier bleiben.
    static func applyOnce(_ row: SyncRow, to table: SyncTable, in context: ModelContext) throws {
        guard table == .todoTasks, row.string("recurrence") == TodoRecurrence.once.rawValue,
              let id = row.uuid("id"),
              let model = try context.fetch(FetchDescriptor<TodoTask>(predicate: #Predicate { $0.id == id })).first
        else { return }
        model.recurrence = .once
        model.timesPerPeriod = 0
        model.weekday = nil
        model.weekdaysMask = 0
        if row["interval_days"] != nil { model.intervalDays = row.int("interval_days") ?? 1 }
        if row["next_due"] != nil { model.nextDue = row.string("next_due") }
        if row["reminder_minutes"] != nil { model.reminderMinutes = row.int("reminder_minutes") }
        model.isCompleted = row.bool("is_completed") ?? false
        model.completedAt = SyncFormat.date(fromTimestamp: row.string("completed_at"))
    }

    // MARK: Symbol und Farbe

    /// Für Zeilen, die beim Umstieg auf Symbol und Farbe hier geändert und noch
    /// nicht hochgeladen waren: Was hier nicht gewählt ist, kommt vom Server.
    static func applyStyle(_ row: SyncRow, to table: SyncTable, in context: ModelContext) throws {
        guard table == .todoTasks, let id = row.uuid("id"),
              let model = try context.fetch(FetchDescriptor<TodoTask>(predicate: #Predicate { $0.id == id })).first
        else { return }
        if model.symbolName.isEmpty { model.symbolName = row.string("symbol_name") ?? "" }
        if model.colorName.isEmpty { model.colorName = row.string("color_name") ?? "" }
    }

    /// Die Zeile ohne gewähltes Symbol und Farbe, wie sie der Server nach der
    /// Migration hat.
    nonisolated static func withoutStyle(_ row: SyncRow, in table: SyncTable) -> SyncRow {
        withStyle(of: [:], in: row, table: table)
    }

    /// `row` mit Symbol und Farbe aus `source` (fehlt dort etwas: leer).
    /// Spalten, die `row` nicht hat, kommen nicht dazu.
    nonisolated static func withStyle(of source: SyncRow, in row: SyncRow, table: SyncTable) -> SyncRow {
        var result = row
        for column in styleColumns[table] ?? [] where row[column] != nil {
            result[column] = source[column] ?? .string("")
        }
        return result
    }

    /// Die Serverzeile, darin Symbol und Farbe von hier, soweit hier gewählt.
    nonisolated static func keepingStyle(of local: SyncRow, in row: SyncRow, table: SyncTable) -> SyncRow {
        var result = row
        for column in styleColumns[table] ?? [] {
            if let value = local.string(column), !value.isEmpty { result[column] = .string(value) }
        }
        return result
    }

    // MARK: Erledigungen

    /// Legt eine Erledigung vom Server an, ändert sie oder entfernt sie, wenn sie
    /// zurückgenommen wurde.
    static func applyCompletion(_ row: SyncRow, in context: ModelContext) throws {
        guard let id = row.uuid("id") else { return }
        let existing = try context.fetch(FetchDescriptor<TaskCompletion>(predicate: #Predicate { $0.id == id })).first
        if row.isDeleted {
            if let existing { context.delete(existing) }
            return
        }
        guard let household = row.uuid("household_id"), let list = row.uuid("list_id"),
              let task = row.uuid("task_id") else { return }
        let model = existing ?? {
            let created = TaskCompletion(id: id, householdID: household, listID: list, taskID: task)
            context.insert(created)
            return created
        }()
        model.householdID = household
        model.listID = list
        model.taskID = task
        model.userID = row.uuid("user_id")
        model.title = row.string("title") ?? ""
        // Ausgelassen heißt immer 0 Punkte, auch wenn eine Zeile anderes behauptet.
        model.points = row.bool("skipped") == true ? 0 : row.int("points") ?? 0
        model.dueOn = row.string("due_on") ?? ""
        model.doneOn = row.string("done_on") ?? ""
        model.nextDueSet = row.string("next_due_set") ?? ""
        model.createdAt = SyncFormat.date(fromTimestamp: row.string("created_at")) ?? .now
    }

    /// Entfernt die Erledigungen aller Haushalte außer `keeping` (nil: alle).
    @discardableResult
    static func removeCompletions(keeping households: Set<String>?, in context: ModelContext) throws -> Int {
        let all = try context.fetch(FetchDescriptor<TaskCompletion>())
        let gone = all.filter { households?.contains(SyncFormat.key($0.householdID)) != true }
        gone.forEach(context.delete)
        return gone.count
    }

    private static func insert<Model: PersistentModel>(
        _ model: Model, into context: ModelContext, setID: (Model) -> Void
    ) -> Model {
        setID(model)
        context.insert(model)
        return model
    }

    /// Entfernt die Listen mit ihren Einträgen von diesem Gerät, außer denen
    /// anderer Konten (`ignored`), dazu alle Erledigungen. Rezepte und
    /// Gewohnheiten gehen gesondert (`removeSyncedRecipes`,
    /// `removeSyncedHabits`), nur soweit der Server sie hat. Speichert nicht.
    static func removeLists(except ignored: Set<String>, in context: ModelContext) throws {
        func goes(_ table: SyncTable, _ id: UUID, in listID: UUID?) -> Bool {
            let list = listID.flatMap { id in table.parents.first.map { SyncState.key($0.table, SyncFormat.key(id)) } }
            return !ignored.contains(SyncState.key(table, SyncFormat.key(id))) && !(list.map(ignored.contains) ?? false)
        }
        try context.fetch(FetchDescriptor<ShoppingListItem>())
            .filter { goes(.shoppingItems, $0.id, in: $0.listID) }.forEach(context.delete)
        try context.fetch(FetchDescriptor<ShoppingListItemHistory>())
            .filter { goes(.shoppingHistory, $0.id, in: $0.listID) }.forEach(context.delete)
        try context.fetch(FetchDescriptor<ShoppingList>())
            .filter { goes(.shoppingLists, $0.id, in: nil) }.forEach(context.delete)
        try context.fetch(FetchDescriptor<TodoTask>())
            .filter { goes(.todoTasks, $0.id, in: $0.listID) }.forEach(context.delete)
        try context.fetch(FetchDescriptor<TodoList>())
            .filter { goes(.todoLists, $0.id, in: nil) }.forEach(context.delete)
        try removeCompletions(keeping: nil, in: context)
    }

    /// Entfernt lokale Zeilen. Beim Löschen einer Liste gehen ihre Einträge mit
    /// (alles, was sie in `SyncTable.parents` nennt).
    static func delete(ids: [String], from table: SyncTable, in context: ModelContext) throws {
        let uuids = Set(ids.compactMap(UUID.init(uuidString:)))
        guard !uuids.isEmpty else { return }
        switch table {
        case .shoppingLists:
            for model in try context.fetch(FetchDescriptor<ShoppingList>()) where uuids.contains(model.id) {
                try context.fetch(FetchDescriptor<ShoppingListItem>()).filter { $0.listID == model.id }
                    .forEach(context.delete)
                try context.fetch(FetchDescriptor<ShoppingListItemHistory>()).filter { $0.listID == model.id }
                    .forEach(context.delete)
                context.delete(model)
            }
        case .shoppingItems:
            try context.fetch(FetchDescriptor<ShoppingListItem>()).filter { uuids.contains($0.id) }
                .forEach(context.delete)
        case .shoppingHistory:
            try context.fetch(FetchDescriptor<ShoppingListItemHistory>()).filter { uuids.contains($0.id) }
                .forEach(context.delete)
        case .todoLists:
            for model in try context.fetch(FetchDescriptor<TodoList>()) where uuids.contains(model.id) {
                try context.fetch(FetchDescriptor<TodoTask>()).filter { $0.listID == model.id }
                    .forEach(context.delete)
                context.delete(model)
            }
        case .todoTasks:
            try context.fetch(FetchDescriptor<TodoTask>()).filter { uuids.contains($0.id) }
                .forEach(context.delete)
        case .recipes, .recipeBooks, .recipeBookEntries:
            try deleteRecipeRows(ids: uuids, from: table, in: context)
        case .habits, .habitCompletions:
            try deleteHabitRows(ids: uuids, from: table, in: context)
        }
    }
}
