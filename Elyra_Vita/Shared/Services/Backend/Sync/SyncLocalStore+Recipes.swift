import CryptoKit
import Foundation
import SwiftData

/// Rezepte, Rezeptbücher und Bucheinträge als Zeilen (#26).
///
/// - Zutaten und Schritte gehen als JSON im Rezept mit (`ingredients`,
///   `steps`), in der Reihenfolge ihrer Position. Lokal bleiben es eigene
///   Modelle; der Editor legt sie beim Speichern neu an, das ändert die Zeile
///   nur, wenn sich der Inhalt ändert.
/// - Ein Bucheintrag hat die feste ID `entryID(book:recipe:)`. Die lokale ID
///   der Zuordnung spielt keine Rolle: Legt der Editor sie neu an, ist es
///   dieselbe Zeile, und auf dem Server wird nichts gelöscht.
extension SyncLocalStore {
    /// Feste ID eines Bucheintrags: die ersten 16 Bytes von
    /// sha256("<buch-id>/<rezept-id>"), beide klein geschrieben. Dieselbe
    /// Rechnung wie `private.recipe_book_entry_id` auf dem Server.
    nonisolated static func entryID(book: UUID, recipe: UUID) -> UUID {
        let digest = Array(SHA256.hash(data: Data("\(SyncFormat.key(book))/\(SyncFormat.key(recipe))".utf8)))
        return UUID(uuid: (
            digest[0], digest[1], digest[2], digest[3], digest[4], digest[5], digest[6], digest[7],
            digest[8], digest[9], digest[10], digest[11], digest[12], digest[13], digest[14], digest[15]
        ))
    }

    static func recipeRows(of table: SyncTable, in context: ModelContext) throws -> [String: SyncRow] {
        var result: [String: SyncRow] = [:]
        switch table {
        case .recipes:
            // Zutaten und Schritte einmal für alle Rezepte laden statt je Rezept.
            let ingredients = Dictionary(grouping: try context.fetch(FetchDescriptor<RecipeIngredient>()), by: \.recipeID)
            let steps = Dictionary(grouping: try context.fetch(FetchDescriptor<RecipeStep>()), by: \.recipeID)
            for model in try context.fetch(FetchDescriptor<Recipe>()) {
                result[SyncFormat.key(model.id)] = [
                    "id": SyncFormat.value(model.id),
                    "title": SyncFormat.value(model.title),
                    "note": SyncFormat.value(model.note),
                    "servings": SyncFormat.value(model.servings),
                    "prep_minutes": SyncFormat.value(model.prepMinutes),
                    "category": SyncFormat.value(model.category),
                    "image_url": SyncFormat.value(model.imageURL),
                    "source_url": SyncFormat.value(model.sourceURL),
                    "is_favorite": SyncFormat.value(model.isFavorite),
                    "calories_per_serving": SyncFormat.value(model.caloriesPerServing),
                    "protein_per_serving": SyncFormat.value(model.proteinPerServing),
                    "carbohydrates_per_serving": SyncFormat.value(model.carbohydratesPerServing),
                    "fat_per_serving": SyncFormat.value(model.fatPerServing),
                    "ingredients": ingredientsValue(ingredients[model.id] ?? []),
                    "steps": stepsValue(steps[model.id] ?? []),
                    "created_at": SyncFormat.timestamp(model.createdAt),
                ]
            }
        case .recipeBooks:
            for model in try context.fetch(FetchDescriptor<RecipeBook>()) {
                result[SyncFormat.key(model.id)] = [
                    "id": SyncFormat.value(model.id),
                    "name": SyncFormat.value(model.name),
                    "created_at": SyncFormat.timestamp(model.createdAt),
                ]
            }
        case .recipeBookEntries:
            // Ohne created_at: Der Editor legt die Zuordnung bei jedem Speichern
            // neu an; der Eintrag bliebe sonst nie gleich.
            for model in try context.fetch(FetchDescriptor<RecipeBookMembership>()) {
                let id = entryID(book: model.bookID, recipe: model.recipeID)
                result[SyncFormat.key(id)] = [
                    "id": SyncFormat.value(id),
                    "book_id": SyncFormat.value(model.bookID),
                    "recipe_id": SyncFormat.value(model.recipeID),
                ]
            }
        default:
            break
        }
        return result
    }

    /// Feste Reihenfolge: Position, bei gleicher Position Anlage und ID.
    private static func ordered<Model>(
        _ models: [Model], position: (Model) -> Int, created: (Model) -> Date, id: (Model) -> UUID
    ) -> [Model] {
        models.sorted {
            (position($0), created($0), SyncFormat.key(id($0))) < (position($1), created($1), SyncFormat.key(id($1)))
        }
    }

    private static func ingredientsValue(_ models: [RecipeIngredient]) -> SyncValue {
        .array(ordered(models, position: \.position, created: \.createdAt, id: \.id).map {
            .object(["name": .string($0.name), "amount": .string($0.amount), "unit": .string($0.unit)])
        })
    }

    private static func stepsValue(_ models: [RecipeStep]) -> SyncValue {
        .array(ordered(models, position: \.position, created: \.createdAt, id: \.id).map {
            .object(["instruction": .string($0.instruction), "duration_seconds": .int($0.durationSeconds)])
        })
    }

    /// Legt die Zeilen an oder überschreibt den lokalen Stand mit ihnen. Lädt
    /// Rezepte, Zutaten, Schritte und Zuordnungen einmal für alle Zeilen statt
    /// je Zeile: Nach dem ersten Hochladen kommen alle Rezepte einmal zurück.
    /// Liefert die IDs (klein geschrieben) der Zeilen, die sich geändert haben.
    @discardableResult
    static func applyRecipeRows(_ rows: [SyncRow], to table: SyncTable, in context: ModelContext) throws -> Set<String> {
        var changedIDs: Set<String> = []
        switch table {
        case .recipes:
            var recipes = Dictionary(
                try context.fetch(FetchDescriptor<Recipe>()).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
            )
            let ingredients = Dictionary(grouping: try context.fetch(FetchDescriptor<RecipeIngredient>()), by: \.recipeID)
            let steps = Dictionary(grouping: try context.fetch(FetchDescriptor<RecipeStep>()), by: \.recipeID)
            for row in rows {
                guard let id = row.uuid("id") else { continue }
                let model = recipes[id] ?? {
                    let inserted = Recipe(title: "")
                    inserted.id = id
                    context.insert(inserted)
                    recipes[id] = inserted
                    return inserted
                }()
                // Nur Geändertes setzen: Kommen die eigenen Zeilen zurück, bleibt
                // so jedes Rezept unberührt und muss nicht neu gespeichert werden.
                var changed = false
                assign(&changed, model, \.title, row.string("title") ?? "")
                assign(&changed, model, \.note, row.string("note") ?? "")
                assign(&changed, model, \.servings, row.int("servings") ?? 2)
                assign(&changed, model, \.prepMinutes, row.int("prep_minutes") ?? 0)
                assign(&changed, model, \.category, row.string("category") ?? "")
                assign(&changed, model, \.imageURL, row.string("image_url") ?? "")
                assign(&changed, model, \.sourceURL, row.string("source_url") ?? "")
                assign(&changed, model, \.isFavorite, row.bool("is_favorite") ?? false)
                assign(&changed, model, \.caloriesPerServing, row.double("calories_per_serving") ?? 0)
                assign(&changed, model, \.proteinPerServing, row.double("protein_per_serving") ?? 0)
                assign(&changed, model, \.carbohydratesPerServing, row.double("carbohydrates_per_serving") ?? 0)
                assign(&changed, model, \.fatPerServing, row.double("fat_per_serving") ?? 0)
                assignTimestamp(&changed, model, \.createdAt, row.string("created_at"))
                if replaceIngredients(ingredients[id] ?? [], of: id, with: row.array("ingredients") ?? [], in: context) {
                    changed = true
                }
                if replaceSteps(steps[id] ?? [], of: id, with: row.array("steps") ?? [], in: context) {
                    changed = true
                }
                if changed {
                    model.updatedAt = SyncFormat.date(fromTimestamp: row.string("updated_at")) ?? .now
                    changedIDs.insert(SyncFormat.key(id))
                }
            }
        case .recipeBooks:
            var books = Dictionary(
                try context.fetch(FetchDescriptor<RecipeBook>()).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
            )
            for row in rows {
                guard let id = row.uuid("id") else { continue }
                let model = books[id] ?? {
                    let inserted = RecipeBook(name: "")
                    inserted.id = id
                    context.insert(inserted)
                    books[id] = inserted
                    return inserted
                }()
                var changed = false
                assign(&changed, model, \.name, row.string("name") ?? "")
                assignTimestamp(&changed, model, \.createdAt, row.string("created_at"))
                if changed {
                    model.updatedAt = SyncFormat.date(fromTimestamp: row.string("updated_at")) ?? .now
                    changedIDs.insert(SyncFormat.key(id))
                }
            }
        case .recipeBookEntries:
            // Gibt es die Zuordnung schon (mit welcher lokalen ID auch immer), bleibt sie.
            var known = Set(try context.fetch(FetchDescriptor<RecipeBookMembership>())
                .map { entryID(book: $0.bookID, recipe: $0.recipeID) })
            for row in rows {
                guard let id = row.uuid("id"), let book = row.uuid("book_id"), let recipe = row.uuid("recipe_id"),
                      !known.contains(id) else { continue }
                let model = RecipeBookMembership(recipeID: recipe, bookID: book)
                model.id = id
                model.createdAt = SyncFormat.date(fromTimestamp: row.string("created_at")) ?? .now
                model.updatedAt = SyncFormat.date(fromTimestamp: row.string("updated_at")) ?? .now
                context.insert(model)
                known.insert(id)
                changedIDs.insert(SyncFormat.key(id))
            }
        default:
            break
        }
        return changedIDs
    }

    /// Ersetzt die Zutaten nur, wenn sie sich unterscheiden: So bleiben ihre
    /// lokalen IDs, solange nichts geändert wurde.
    @discardableResult
    private static func replaceIngredients(
        _ current: [RecipeIngredient], of recipeID: UUID, with items: [SyncValue], in context: ModelContext
    ) -> Bool {
        guard ingredientsValue(current) != .array(items) else { return false }
        current.forEach(context.delete)
        for (index, item) in items.enumerated() {
            let fields = item.objectValue ?? [:]
            context.insert(RecipeIngredient(
                recipeID: recipeID,
                name: fields["name"]?.stringValue ?? "",
                amount: fields["amount"]?.stringValue ?? "",
                unit: fields["unit"]?.stringValue ?? "",
                position: index
            ))
        }
        return true
    }

    @discardableResult
    private static func replaceSteps(
        _ current: [RecipeStep], of recipeID: UUID, with items: [SyncValue], in context: ModelContext
    ) -> Bool {
        guard stepsValue(current) != .array(items) else { return false }
        current.forEach(context.delete)
        for (index, item) in items.enumerated() {
            let fields = item.objectValue ?? [:]
            context.insert(RecipeStep(
                recipeID: recipeID,
                instruction: fields["instruction"]?.stringValue ?? "",
                position: index,
                durationSeconds: fields["duration_seconds"]?.intValue ?? 0
            ))
        }
        return true
    }

    /// Wie `assign`, verglichen auf Millisekunden (so genau speichert der Server).
    private static func assignTimestamp<Model>(
        _ changed: inout Bool, _ model: Model, _ keyPath: ReferenceWritableKeyPath<Model, Date>, _ text: String?
    ) {
        guard let value = SyncFormat.date(fromTimestamp: text),
              SyncFormat.timestamp(value) != SyncFormat.timestamp(model[keyPath: keyPath]) else { return }
        model[keyPath: keyPath] = value
        changed = true
    }

    /// Setzt den Wert nur, wenn er sich unterscheidet, und merkt sich das.
    private static func assign<Model, Value: Equatable>(
        _ changed: inout Bool, _ model: Model, _ keyPath: ReferenceWritableKeyPath<Model, Value>, _ value: Value
    ) {
        guard model[keyPath: keyPath] != value else { return }
        model[keyPath: keyPath] = value
        changed = true
    }

    /// Entfernt lokale Zeilen. Ein Rezept nimmt Zutaten, Schritte und seine
    /// Bucheinträge mit, ein Buch seine Bucheinträge (die Rezepte bleiben).
    static func deleteRecipeRows(ids: Set<UUID>, from table: SyncTable, in context: ModelContext) throws {
        switch table {
        case .recipes:
            for model in try context.fetch(FetchDescriptor<Recipe>()) where ids.contains(model.id) {
                try RecipeStore.deleteRelatedData(of: model.id, in: context)
                context.delete(model)
            }
        case .recipeBooks:
            let books = try context.fetch(FetchDescriptor<RecipeBook>()).filter { ids.contains($0.id) }
            let bookIDs = Set(books.map(\.id))
            try context.fetch(FetchDescriptor<RecipeBookMembership>()).filter { bookIDs.contains($0.bookID) }
                .forEach(context.delete)
            books.forEach(context.delete)
        case .recipeBookEntries:
            try context.fetch(FetchDescriptor<RecipeBookMembership>())
                .filter { ids.contains(entryID(book: $0.bookID, recipe: $0.recipeID)) }
                .forEach(context.delete)
        default:
            break
        }
    }

    /// Beim Abmelden ohne „Daten behalten“: Rezepte und Bücher, die der
    /// Server hat, gehen von diesem Gerät. Was nur hier liegt (Server ohne
    /// Rezepte, ungültig, von einem anderen Konto), bleibt.
    static func removeSyncedRecipes(known state: SyncState, in context: ModelContext) throws {
        guard state.recipesAvailable else { return }
        for table in SyncTableGroup.recipes.tables.reversed() {
            let prefix = "\(table.rawValue)/"
            let ids = state.fingerprints.keys.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
            try delete(ids: ids, from: table, in: context)
        }
    }
}

/// Die Grenzen der Datenbank (`20261224100000_recipes.sql`), vor dem
/// Hochladen geprüft. Was sie verletzt, bleibt lokal liegen, statt den ganzen
/// Abgleich anzuhalten.
nonisolated enum RecipeSyncRules {
    static let maxIngredients = 200
    static let maxSteps = 100
    static let maxJSONBytes = 65536

    static func isValid(_ row: SyncRow, in table: SyncTable) -> Bool {
        switch table {
        case .recipes: isValidRecipe(row)
        case .recipeBooks: text(row["name"], max: 200)
        default: true
        }
    }

    static func isValidRecipe(_ row: SyncRow) -> Bool {
        guard text(row["title"], max: 200), text(row["note"], max: 10000), text(row["category"], max: 100),
              webAddress(row.string("image_url")), webAddress(row.string("source_url")),
              let servings = row.int("servings"), (1 ... 100).contains(servings),
              let minutes = row.int("prep_minutes"), (0 ... 10000).contains(minutes)
        else { return false }
        for column in ["calories_per_serving", "protein_per_serving", "carbohydrates_per_serving", "fat_per_serving"] {
            guard let value = row.double(column), (0 ... 100_000).contains(value) else { return false }
        }
        guard let ingredients = row.array("ingredients"), ingredients.count <= maxIngredients,
              let steps = row.array("steps"), steps.count <= maxSteps,
              jsonSize(ingredients) <= maxJSONBytes, jsonSize(steps) <= maxJSONBytes
        else { return false }
        let validIngredients = ingredients.allSatisfy { item in
            guard let fields = item.objectValue, Set(fields.keys) == ["name", "amount", "unit"] else { return false }
            return text(fields["name"], max: 500) && text(fields["amount"], max: 100) && text(fields["unit"], max: 100)
        }
        let validSteps = steps.allSatisfy { item in
            guard let fields = item.objectValue, Set(fields.keys) == ["instruction", "duration_seconds"],
                  case let .int(seconds) = fields["duration_seconds"] else { return false }
            return text(fields["instruction"], max: 10000) && (0 ... 86400).contains(seconds)
        }
        return validIngredients && validSteps
    }

    /// Text mit höchstens `max` Zeichen, wie Postgres sie zählt (Unicode-
    /// Zeichen). Ein Nullzeichen nimmt Postgres gar nicht an.
    private static func text(_ value: SyncValue?, max: Int) -> Bool {
        guard let string = value?.stringValue else { return false }
        return string.unicodeScalars.count <= max && !string.unicodeScalars.contains("\u{0}")
    }

    /// Leer oder http(s), höchstens 2.000 Zeichen.
    private static func webAddress(_ value: String?) -> Bool {
        guard let value else { return false }
        if value.isEmpty { return true }
        let lower = value.lowercased()
        return value.unicodeScalars.count <= 2000 && !value.unicodeScalars.contains("\u{0}")
            && (lower.hasPrefix("http://") || lower.hasPrefix("https://"))
    }

    /// Größe, wie Postgres die Liste als Text schreibt: knapp geschätzt, mit
    /// Leerzeichen nach Doppelpunkt und Komma und Zeichen, die Swift
    /// anders maskiert.
    private static func jsonSize(_ items: [SyncValue]) -> Int {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let bytes = try? encoder.encode(items).count else { return Int.max }
        return bytes + 8 * items.count
    }
}
