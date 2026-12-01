import SwiftData
import SwiftUI

struct SharedResourcePickerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    let household: Household

    @Query(sort: \TodoList.updatedAt, order: .reverse) private var todoLists: [TodoList]
    @Query(sort: \ShoppingList.updatedAt, order: .reverse) private var shoppingLists: [ShoppingList]
    @Query(sort: \RecipeBook.updatedAt, order: .reverse) private var recipeBooks: [RecipeBook]
    @Query(sort: \Recipe.updatedAt, order: .reverse) private var recipes: [Recipe]
    @Query private var existingGrants: [SharedResourceGrant]
    @State private var selectedIDs: Set<String> = []

    var body: some View {
        NavigationStack {
            List {
                resourceSection("To-do-Listen", type: .todoList, resources: todoLists.map { ($0.id, $0.name) })
                resourceSection("Einkaufslisten", type: .shoppingList, resources: shoppingLists.map { ($0.id, $0.name) })
                resourceSection("Rezeptbücher", type: .recipeBook, resources: recipeBooks.map { ($0.id, $0.name) })
                resourceSection("Rezepte", type: .recipe, resources: recipes.map { ($0.id, $0.title) })
            }
            .navigationTitle("Inhalte teilen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { save() }
                }
            }
        }
        .onAppear {
            selectedIDs = Set(
                existingGrants
                    .filter { $0.householdID == household.id && !$0.isRevoked }
                    .map { key(type: $0.resourceType, id: $0.resourceID) }
            )
        }
    }

    private func resourceSection(
        _ title: String,
        type: SharedResourceType,
        resources: [(UUID, String)]
    ) -> some View {
        Section(title) {
            if resources.isEmpty {
                Text("Keine Einträge vorhanden")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(resources, id: \.0) { resource in
                    let resourceKey = key(type: type, id: resource.0)
                    Button {
                        if selectedIDs.contains(resourceKey) {
                            selectedIDs.remove(resourceKey)
                        } else {
                            selectedIDs.insert(resourceKey)
                        }
                    } label: {
                        HStack {
                            Label(resource.1, systemImage: type.icon)
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: selectedIDs.contains(resourceKey) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selectedIDs.contains(resourceKey) ? .green : .secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func key(type: SharedResourceType, id: UUID) -> String {
        "\(type.rawValue):\(id.uuidString)"
    }

    private func save() {
        let currentlySelected = Set(
            existingGrants
                .filter { $0.householdID == household.id && !$0.isRevoked }
                .map { key(type: $0.resourceType, id: $0.resourceID) }
        )

        for grant in existingGrants where grant.householdID == household.id && !grant.isRevoked {
            let grantKey = key(type: grant.resourceType, id: grant.resourceID)
            if !selectedIDs.contains(grantKey) {
                grant.revoke()
            }
        }

        let resources = allResources()
        for resource in resources where selectedIDs.contains(key(type: resource.type, id: resource.id)) && !currentlySelected.contains(key(type: resource.type, id: resource.id)) {
            modelContext.insert(
                SharedResourceGrant(
                    householdID: household.id,
                    resourceType: resource.type,
                    resourceID: resource.id,
                    displayName: resource.name
                )
            )
        }

        if PersistenceErrorReporter.save(modelContext, operation: "Freigaben aktualisieren") {
            dismiss()
        }
    }

    private func allResources() -> [(type: SharedResourceType, id: UUID, name: String)] {
        todoLists.map { (.todoList, $0.id, $0.name) } +
            shoppingLists.map { (.shoppingList, $0.id, $0.name) } +
            recipeBooks.map { (.recipeBook, $0.id, $0.name) } +
            recipes.map { (.recipe, $0.id, $0.title) }
    }
}
