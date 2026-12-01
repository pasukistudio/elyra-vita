import CloudKit
import Foundation

@MainActor
final class CloudKitSharedContentService {
    private let container: CKContainer

    init(container: CKContainer = CKContainer(identifier: CloudKitHouseholdSharingService.containerIdentifier)) {
        self.container = container
    }

    func fetchSharedContent(for household: Household) async throws -> [SharedContentItem] {
        guard !household.cloudRecordName.isEmpty else {
            throw CloudKitSharedContentError.householdNotShared
        }

        let zoneID = CKRecord.ID(recordName: household.cloudRecordName).zoneID
        var items: [SharedContentItem] = []
        for recordType in sharedRecordTypes where !recordType.contains("Task") && !recordType.contains("Item") && !recordType.contains("Ingredient") && !recordType.contains("Step") {
            let operation = CKQueryOperation(query: CKQuery(recordType: recordType, predicate: NSPredicate(value: true)))
            operation.zoneID = zoneID
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                operation.recordFetchedBlock = { record in
                    let title = (record["name"] as? String) ?? (record["title"] as? String) ?? "Geteilter Inhalt"
                    let permission = SharedResourcePermission(rawValue: (record["permission"] as? String) ?? SharedResourcePermission.view.rawValue) ?? .view
                    items.append(SharedContentItem(title: title, type: recordType, recordID: record.recordID, householdRecordName: household.cloudRecordName, permission: permission))
                }
                operation.queryCompletionBlock = { _, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
                container.sharedCloudDatabase.add(operation)
            }
        }
        return items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func fetchSharedChildren(of item: SharedContentItem) async throws -> [SharedContentChild] {
        let parentID = item.recordID
        let childTypes: [CKRecord.RecordType]
        switch item.type {
        case "SharedTodoList": childTypes = ["SharedTodoTask"]
        case "SharedShoppingList": childTypes = ["SharedShoppingItem"]
        case "SharedRecipeBook": childTypes = ["SharedRecipe"]
        case "SharedRecipe": childTypes = ["SharedRecipeIngredient", "SharedRecipeStep"]
        default: childTypes = []
        }

        var children: [SharedContentChild] = []
        for childType in childTypes {
            let operation = CKQueryOperation(query: CKQuery(recordType: childType, predicate: NSPredicate(value: true)))
            operation.zoneID = parentID.zoneID
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                operation.recordFetchedBlock = { record in
                    guard record.parent?.recordID == parentID else { return }
                    let title = (record["title"] as? String) ?? (record["name"] as? String) ?? (record["instruction"] as? String) ?? "Geteilter Eintrag"
                    children.append(SharedContentChild(title: title, type: childType, recordID: record.recordID, isCompleted: (record["isCompleted"] as? Bool) ?? false))
                }
                operation.queryCompletionBlock = { _, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
                container.sharedCloudDatabase.add(operation)
            }
        }
        return children
    }

    func updateCompletion(for child: SharedContentChild, completed: Bool) async throws {
        var database: CKDatabase
        let record: CKRecord
        do {
            database = container.privateCloudDatabase
            record = try await database.record(for: child.recordID)
        } catch {
            database = container.sharedCloudDatabase
            record = try await database.record(for: child.recordID)
        }
        record["isCompleted"] = completed as CKRecordValue
        if completed {
            record["completedAt"] = Date() as CKRecordValue
        } else {
            record["completedAt"] = nil
        }
        record["updatedAt"] = Date() as CKRecordValue
        try await save(record, to: database)
    }

    func updateTitle(for child: SharedContentChild, title: String) async throws {
        let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedTitle.isEmpty else { return }
        var database: CKDatabase
        let record: CKRecord
        do {
            database = container.privateCloudDatabase
            record = try await database.record(for: child.recordID)
        } catch {
            database = container.sharedCloudDatabase
            record = try await database.record(for: child.recordID)
        }
        if child.type == "SharedRecipeStep" {
            record["instruction"] = cleanedTitle as CKRecordValue
        } else if child.type == "SharedRecipeIngredient" || child.type == "SharedShoppingItem" {
            record["name"] = cleanedTitle as CKRecordValue
        } else {
            record["title"] = cleanedTitle as CKRecordValue
        }
        record["updatedAt"] = Date() as CKRecordValue
        try await save(record, to: database)
    }

    func updateTitle(for item: SharedContentItem, title: String) async throws {
        guard item.permission == .edit else { throw CloudKitSharedContentError.readOnly }
        let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedTitle.isEmpty else { return }

        var database: CKDatabase
        let record: CKRecord
        do {
            database = container.privateCloudDatabase
            record = try await database.record(for: item.recordID)
        } catch {
            database = container.sharedCloudDatabase
            record = try await database.record(for: item.recordID)
        }

        if item.type == "SharedRecipe" {
            record["title"] = cleanedTitle as CKRecordValue
        } else {
            record["name"] = cleanedTitle as CKRecordValue
        }
        try await save(record, to: database)
    }

    func sync(
        household: Household,
        grants: [SharedResourceGrant],
        todoLists: [TodoList],
        todoTasks: [TodoTask],
        shoppingLists: [ShoppingList],
        shoppingItems: [ShoppingListItem],
        recipeBooks: [RecipeBook],
        recipes: [Recipe],
        ingredients: [RecipeIngredient],
        steps: [RecipeStep],
        memberships: [RecipeBookMembership]
    ) async throws {
        guard !household.cloudRecordName.isEmpty else {
            throw CloudKitSharedContentError.householdNotShared
        }

        let rootID = CKRecord.ID(recordName: household.cloudRecordName)
        var records: [CKRecord] = []
        var recordIDs = Set<CKRecord.ID>()
        let activeGrants = grants.filter { $0.householdID == household.id && !$0.isRevoked }

        for grant in activeGrants {
            switch grant.resourceType {
            case .todoList:
                guard let list = todoLists.first(where: { $0.id == grant.resourceID }) else { continue }
                add(todoList: list, rootID: rootID, to: &records, ids: &recordIDs)
                for task in todoTasks where task.listID == list.id {
                    add(todoTask: task, rootID: rootID, parentID: list.id, to: &records, ids: &recordIDs)
                }
            case .shoppingList:
                guard let list = shoppingLists.first(where: { $0.id == grant.resourceID }) else { continue }
                add(shoppingList: list, rootID: rootID, to: &records, ids: &recordIDs)
                for item in shoppingItems where item.listID == list.id {
                    add(shoppingItem: item, rootID: rootID, parentID: list.id, to: &records, ids: &recordIDs)
                }
            case .recipeBook:
                guard let book = recipeBooks.first(where: { $0.id == grant.resourceID }) else { continue }
                add(recipeBook: book, rootID: rootID, to: &records, ids: &recordIDs)
                let recipeIDs = memberships.filter { $0.bookID == book.id }.map(\.recipeID)
                addRecipes(recipeIDs, rootID: rootID, parentID: book.id, recipes: recipes, ingredients: ingredients, steps: steps, to: &records, ids: &recordIDs)
            case .recipe:
                addRecipes([grant.resourceID], rootID: rootID, parentID: nil, recipes: recipes, ingredients: ingredients, steps: steps, to: &records, ids: &recordIDs)
            }
        }

        for grant in activeGrants {
            let rootRecordName = recordName(for: grant.resourceType, id: grant.resourceID)
            records.first { $0.recordID.recordName == rootRecordName }?["permission"] = grant.permission.rawValue as CKRecordValue
        }

        if !records.isEmpty {
            try await save(records)
        }
        let staleRecordIDs = try await staleRecordIDs(in: rootID.zoneID, excluding: recordIDs)
        if !staleRecordIDs.isEmpty {
            try await delete(staleRecordIDs)
        }
    }

    private func addRecipes(
        _ recipeIDs: [UUID],
        rootID: CKRecord.ID,
        parentID: UUID?,
        recipes: [Recipe],
        ingredients: [RecipeIngredient],
        steps: [RecipeStep],
        to records: inout [CKRecord],
        ids: inout Set<CKRecord.ID>
    ) {
        for recipeID in Set(recipeIDs) {
            guard let recipe = recipes.first(where: { $0.id == recipeID }) else { continue }
            add(recipe: recipe, rootID: rootID, parentID: parentID.map { "SharedRecipeBook-\($0.uuidString)" }, to: &records, ids: &ids)
            for ingredient in ingredients where ingredient.recipeID == recipe.id {
                add(ingredient: ingredient, rootID: rootID, parentID: recipe.id, to: &records, ids: &ids)
            }
            for step in steps where step.recipeID == recipe.id {
                add(step: step, rootID: rootID, parentID: recipe.id, to: &records, ids: &ids)
            }
        }
    }

    private func add(todoList: TodoList, rootID: CKRecord.ID, to records: inout [CKRecord], ids: inout Set<CKRecord.ID>) {
        let record = make(type: "SharedTodoList", id: todoList.id, rootID: rootID)
        record["name"] = todoList.name as CKRecordValue
        record["updatedAt"] = todoList.updatedAt as CKRecordValue
        append(record, to: &records, ids: &ids)
    }

    private func add(todoTask: TodoTask, rootID: CKRecord.ID, parentID: UUID, to records: inout [CKRecord], ids: inout Set<CKRecord.ID>) {
        let record = make(type: "SharedTodoTask", id: todoTask.id, rootID: rootID, parentRecordName: "SharedTodoList-\(parentID.uuidString)")
        record["listID"] = todoTask.listID.uuidString as CKRecordValue
        record["title"] = todoTask.title as CKRecordValue
        record["note"] = todoTask.note as CKRecordValue
        record["priority"] = todoTask.priority as CKRecordValue
        record["sortOrder"] = todoTask.sortOrder as CKRecordValue
        record["isCompleted"] = todoTask.isCompleted as CKRecordValue
        set(todoTask.dueDate, forKey: "dueDate", on: record)
        set(todoTask.completedAt, forKey: "completedAt", on: record)
        append(record, to: &records, ids: &ids)
    }

    private func add(shoppingList: ShoppingList, rootID: CKRecord.ID, to records: inout [CKRecord], ids: inout Set<CKRecord.ID>) {
        let record = make(type: "SharedShoppingList", id: shoppingList.id, rootID: rootID)
        record["name"] = shoppingList.name as CKRecordValue
        record["updatedAt"] = shoppingList.updatedAt as CKRecordValue
        append(record, to: &records, ids: &ids)
    }

    private func add(shoppingItem: ShoppingListItem, rootID: CKRecord.ID, parentID: UUID, to records: inout [CKRecord], ids: inout Set<CKRecord.ID>) {
        let record = make(type: "SharedShoppingItem", id: shoppingItem.id, rootID: rootID, parentRecordName: "SharedShoppingList-\(parentID.uuidString)")
        record["listID"] = shoppingItem.listID.uuidString as CKRecordValue
        record["name"] = shoppingItem.name as CKRecordValue
        record["quantity"] = shoppingItem.quantity as CKRecordValue
        record["unit"] = shoppingItem.unit as CKRecordValue
        record["note"] = shoppingItem.note as CKRecordValue
        record["isCompleted"] = shoppingItem.isCompleted as CKRecordValue
        record["sortOrder"] = shoppingItem.sortOrder as CKRecordValue
        record["updatedAt"] = shoppingItem.updatedAt as CKRecordValue
        set(shoppingItem.completedAt, forKey: "completedAt", on: record)
        append(record, to: &records, ids: &ids)
    }

    private func add(recipeBook: RecipeBook, rootID: CKRecord.ID, to records: inout [CKRecord], ids: inout Set<CKRecord.ID>) {
        let record = make(type: "SharedRecipeBook", id: recipeBook.id, rootID: rootID)
        record["name"] = recipeBook.name as CKRecordValue
        record["updatedAt"] = recipeBook.updatedAt as CKRecordValue
        append(record, to: &records, ids: &ids)
    }

    private func add(recipe: Recipe, rootID: CKRecord.ID, parentID: String?, to records: inout [CKRecord], ids: inout Set<CKRecord.ID>) {
        let record = make(type: "SharedRecipe", id: recipe.id, rootID: rootID, parentRecordName: parentID)
        record["title"] = recipe.title as CKRecordValue
        record["note"] = recipe.note as CKRecordValue
        record["servings"] = recipe.servings as CKRecordValue
        record["prepMinutes"] = recipe.prepMinutes as CKRecordValue
        record["category"] = recipe.category as CKRecordValue
        record["imageURL"] = recipe.imageURL as CKRecordValue
        record["updatedAt"] = recipe.updatedAt as CKRecordValue
        append(record, to: &records, ids: &ids)
    }

    private func add(ingredient: RecipeIngredient, rootID: CKRecord.ID, parentID: UUID, to records: inout [CKRecord], ids: inout Set<CKRecord.ID>) {
        let record = make(type: "SharedRecipeIngredient", id: ingredient.id, rootID: rootID, parentRecordName: "SharedRecipe-\(parentID.uuidString)")
        record["recipeID"] = ingredient.recipeID.uuidString as CKRecordValue
        record["name"] = ingredient.name as CKRecordValue
        record["amount"] = ingredient.amount as CKRecordValue
        record["unit"] = ingredient.unit as CKRecordValue
        record["position"] = ingredient.position as CKRecordValue
        append(record, to: &records, ids: &ids)
    }

    private func add(step: RecipeStep, rootID: CKRecord.ID, parentID: UUID, to records: inout [CKRecord], ids: inout Set<CKRecord.ID>) {
        let record = make(type: "SharedRecipeStep", id: step.id, rootID: rootID, parentRecordName: "SharedRecipe-\(parentID.uuidString)")
        record["recipeID"] = step.recipeID.uuidString as CKRecordValue
        record["instruction"] = step.instruction as CKRecordValue
        record["durationSeconds"] = step.durationSeconds as CKRecordValue
        record["position"] = step.position as CKRecordValue
        append(record, to: &records, ids: &ids)
    }

    private func make(type: String, id: UUID, rootID: CKRecord.ID, parentRecordName: String? = nil) -> CKRecord {
        let recordID = CKRecord.ID(recordName: "\(type)-\(id.uuidString)", zoneID: rootID.zoneID)
        let record = CKRecord(recordType: type, recordID: recordID)
        record["localID"] = id.uuidString as CKRecordValue
        let parentName = parentRecordName ?? rootID.recordName
        record.parent = CKRecord.Reference(recordID: CKRecord.ID(recordName: parentName, zoneID: rootID.zoneID), action: .none)
        return record
    }

    private func recordName(for type: SharedResourceType, id: UUID) -> String {
        let cloudType: String
        switch type {
        case .todoList: cloudType = "SharedTodoList"
        case .shoppingList: cloudType = "SharedShoppingList"
        case .recipeBook: cloudType = "SharedRecipeBook"
        case .recipe: cloudType = "SharedRecipe"
        }
        return "\(cloudType)-\(id.uuidString)"
    }

    private func append(_ record: CKRecord, to records: inout [CKRecord], ids: inout Set<CKRecord.ID>) {
        guard ids.insert(record.recordID).inserted else { return }
        records.append(record)
    }

    private func set(_ value: Date?, forKey key: String, on record: CKRecord) {
        if let value {
            record[key] = value as CKRecordValue
        }
    }

    private func save(_ records: [CKRecord]) async throws {
        let operation = CKModifyRecordsOperation(recordsToSave: records)
        operation.savePolicy = .changedKeys
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            operation.modifyRecordsCompletionBlock = { _, _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
            container.privateCloudDatabase.add(operation)
        }
    }

    private func save(_ record: CKRecord, to database: CKDatabase, retrying: Bool = true) async throws {
        let operation = CKModifyRecordsOperation(recordsToSave: [record])
        operation.savePolicy = .ifServerRecordUnchanged
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                operation.modifyRecordsCompletionBlock = { _, _, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
                database.add(operation)
            }
        } catch let error as CKError where error.code == .serverRecordChanged && retrying {
            let currentRecord = try await database.record(for: record.recordID)
            for key in record.allKeys() {
                currentRecord[key] = record[key]
            }
            try await save(currentRecord, to: database, retrying: false)
        }
    }

    private func staleRecordIDs(in zoneID: CKRecordZone.ID, excluding expectedIDs: Set<CKRecord.ID>) async throws -> [CKRecord.ID] {
        var found: [CKRecord.ID] = []
        for recordType in sharedRecordTypes {
            let operation = CKQueryOperation(query: CKQuery(recordType: recordType, predicate: NSPredicate(value: true)))
            operation.zoneID = zoneID
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                operation.recordFetchedBlock = { record in
                    if !expectedIDs.contains(record.recordID) {
                        found.append(record.recordID)
                    }
                }
                operation.queryCompletionBlock = { _, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
                container.privateCloudDatabase.add(operation)
            }
        }
        return found
    }

    private func delete(_ recordIDs: [CKRecord.ID]) async throws {
        let operation = CKModifyRecordsOperation(recordsToSave: [], recordIDsToDelete: recordIDs)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            operation.modifyRecordsCompletionBlock = { _, _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
            container.privateCloudDatabase.add(operation)
        }
    }

    private var sharedRecordTypes: [CKRecord.RecordType] {
        [
            "SharedTodoList", "SharedTodoTask", "SharedShoppingList", "SharedShoppingItem",
            "SharedRecipeBook", "SharedRecipe", "SharedRecipeIngredient", "SharedRecipeStep",
        ]
    }
}

struct SharedContentItem: Identifiable {
    let recordID: CKRecord.ID
    let householdRecordName: String
    let title: String
    let type: String
    let permission: SharedResourcePermission

    var id: String {
        "\(householdRecordName):\(recordID.recordName)"
    }

    init(title: String, type: String, recordID: CKRecord.ID, householdRecordName: String, permission: SharedResourcePermission = .view) {
        self.title = title
        self.type = type
        self.recordID = recordID
        self.householdRecordName = householdRecordName
        self.permission = permission
    }

    var icon: String {
        switch type {
        case "SharedTodoList": "checklist"
        case "SharedShoppingList": "cart"
        case "SharedRecipeBook": "books.vertical"
        default: "fork.knife"
        }
    }
}

struct SharedContentChild: Identifiable {
    let id = UUID()
    let title: String
    let type: String
    let recordID: CKRecord.ID
    let isCompleted: Bool
}

enum CloudKitSharedContentError: LocalizedError {
    case householdNotShared
    case readOnly

    var errorDescription: String? {
        switch self {
        case .householdNotShared: "Der Haushalt wurde noch nicht für iCloud freigegeben."
        case .readOnly: "Dieser Inhalt ist nur zum Lesen freigegeben."
        }
    }
}
