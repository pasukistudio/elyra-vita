import Foundation
import SwiftData

// MARK: - Household

/// Lokale Beschreibung eines Haushalts. Die CloudKit-Identität wird bewusst
/// getrennt von den persönlichen SwiftData-Objekten gespeichert.
@Model
final class Household {
    var id: UUID = UUID()
    var name: String = ""
    var cloudRecordName: String = ""
    var roleRawValue: String = HouseholdRole.owner.rawValue
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    init(name: String = "Mein Haushalt") {
        let timestamp = Date()
        id = UUID()
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        cloudRecordName = ""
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

enum HouseholdRole: String, CaseIterable, Identifiable {
    case owner
    case member

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .owner: "Besitzer"
        case .member: "Mitglied"
        }
    }
}

// MARK: - SharedResourceGrant

/// Eine explizite Freigabe eines einzelnen lokalen Inhalts.
///
/// Die lokalen IDs ermöglichen später eine deterministische Spiegelung in
/// den gemeinsamen CloudKit-Record-Zone. Ein fehlender Grant bedeutet immer
/// „privat“; es gibt keinen globalen Freigabe-Schalter.
@Model
final class SharedResourceGrant {
    var id: UUID = UUID()
    var householdID: UUID = UUID()
    var resourceTypeRawValue: String = SharedResourceType.todoList.rawValue
    var resourceID: UUID = UUID()
    var displayName: String = ""
    var permissionRawValue: String = SharedResourcePermission.edit.rawValue
    var isRevoked: Bool = false
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    init(
        householdID: UUID,
        resourceType: SharedResourceType,
        resourceID: UUID,
        displayName: String,
        permission: SharedResourcePermission = .edit
    ) {
        let timestamp = Date()
        id = UUID()
        self.householdID = householdID
        resourceTypeRawValue = resourceType.rawValue
        self.resourceID = resourceID
        self.displayName = displayName
        permissionRawValue = permission.rawValue
        createdAt = timestamp
        updatedAt = timestamp
    }

    var resourceType: SharedResourceType {
        get { SharedResourceType(rawValue: resourceTypeRawValue) ?? .todoList }
        set {
            resourceTypeRawValue = newValue.rawValue
            updatedAt = .now
        }
    }

    var permission: SharedResourcePermission {
        get { SharedResourcePermission(rawValue: permissionRawValue) ?? .edit }
        set {
            permissionRawValue = newValue.rawValue
            updatedAt = .now
        }
    }

    func revoke() {
        isRevoked = true
        updatedAt = .now
    }
}

enum SharedResourceType: String, CaseIterable, Identifiable {
    case todoList
    case shoppingList
    case recipeBook
    case recipe

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .todoList: "To-do-Liste"
        case .shoppingList: "Einkaufsliste"
        case .recipeBook: "Rezeptbuch"
        case .recipe: "Rezept"
        }
    }

    var icon: String {
        switch self {
        case .todoList: "checklist"
        case .shoppingList: "cart"
        case .recipeBook: "books.vertical"
        case .recipe: "fork.knife"
        }
    }
}

enum SharedResourcePermission: String, CaseIterable, Identifiable {
    case view
    case edit

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .view: "Nur ansehen"
        case .edit: "Bearbeiten"
        }
    }
}
