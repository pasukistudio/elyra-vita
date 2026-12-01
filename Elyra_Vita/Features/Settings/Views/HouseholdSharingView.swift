import CloudKit
import SwiftData
import SwiftUI

// MARK: - HouseholdSharingView

/// Verwaltet Haushalte und die explizit ausgewählten Inhalte.
struct HouseholdSharingView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.elyraAccentColor) private var accentColor
    @Query(sort: \Household.updatedAt, order: .reverse) private var households: [Household]
    @Query(sort: \SharedResourceGrant.updatedAt, order: .reverse) private var grants: [SharedResourceGrant]
    @Query private var todoLists: [TodoList]
    @Query private var todoTasks: [TodoTask]
    @Query private var shoppingLists: [ShoppingList]
    @Query private var shoppingItems: [ShoppingListItem]
    @Query private var recipeBooks: [RecipeBook]
    @Query private var recipes: [Recipe]
    @Query private var recipeIngredients: [RecipeIngredient]
    @Query private var recipeSteps: [RecipeStep]
    @Query private var recipeMemberships: [RecipeBookMembership]
    @State private var showingNewHousehold = false
    @State private var selectedHousehold: Household?
    @State private var showingResourcePicker = false
    @State private var sharingHousehold: Household?
    @State private var isSyncing = false
    @State private var syncError: String?
    @State private var sharedContent: [SharedContentItem] = []

    var body: some View {
        List {
            if households.isEmpty {
                ContentUnavailableView {
                    Label("Noch kein Haushalt", systemImage: "person.2")
                } description: {
                    Text("Lege einen Haushalt an, um später gezielt Inhalte mit anderen zu teilen.")
                } actions: {
                    Button("Haushalt anlegen") { showingNewHousehold = true }
                        .tint(accentColor)
                }
            } else {
                ForEach(households) { household in
                    Section {
                        householdRow(household)
                        if selectedHousehold?.id == household.id {
                            grantsForHousehold(household)
                        }
                    } header: {
                        Text(household.name)
                    }
                }
            }
        }
        .navigationTitle("Haushalt & Teilen")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingNewHousehold = true } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Haushalt anlegen")
            }
        }
        .sheet(isPresented: $showingNewHousehold) {
            HouseholdEditorView()
        }
        .sheet(isPresented: $showingResourcePicker) {
            if let selectedHousehold {
                SharedResourcePickerView(household: selectedHousehold)
            }
        }
        .sheet(item: $sharingHousehold) { household in
            CloudSharingControllerView(household: household)
        }
        .onAppear {
            selectedHousehold = selectedHousehold ?? households.first
        }
        .onReceive(NotificationCenter.default.publisher(for: .cloudKitShareAccepted)) { notification in
            guard let metadata = notification.object as? CKShare.Metadata else { return }
            Task { await importAcceptedHousehold(metadata) }
        }
    }

    private func householdRow(_ household: Household) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "person.2.fill")
                .foregroundStyle(accentColor)
            VStack(alignment: .leading, spacing: 3) {
                Text(household.name)
                    .font(.body.weight(.medium))
                Text(household.roleRawValue == HouseholdRole.owner.rawValue ? "Du bist Besitzer" : "Mitglied")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                sharingHousehold = household
            } label: {
                Image(systemName: "person.badge.plus")
            }
            .buttonStyle(.bordered)
            .tint(accentColor)
            .accessibilityLabel("Person zum Haushalt einladen")
            Button(selectedHousehold?.id == household.id ? "Ausgewählt" : "Auswählen") {
                selectedHousehold = household
            }
            .buttonStyle(.bordered)
            .tint(accentColor)
        }
    }

    @ViewBuilder
    private func grantsForHousehold(_ household: Household) -> some View {
        let householdGrants = grants.filter {
            $0.householdID == household.id && !$0.isRevoked
        }

        Button {
            showingResourcePicker = true
        } label: {
            Label("Inhalt auswählen", systemImage: "checkmark.circle.badge.plus")
        }
        .tint(accentColor)

        if !household.cloudRecordName.isEmpty {
            Button {
                Task { await sync(household) }
            } label: {
                Label(isSyncing ? "Synchronisiere …" : "Auswahl mit iCloud synchronisieren", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(isSyncing)
            .tint(accentColor)

            Button {
                Task { await loadSharedContent(household) }
            } label: {
                Label("Gemeinsame Inhalte laden", systemImage: "icloud.and.arrow.down")
            }
            .disabled(isSyncing)
            .tint(accentColor)
        }

        if let syncError {
            Text(syncError)
                .font(.footnote)
                .foregroundStyle(.red)
        }

        ForEach(sharedContent) { item in
            Label(item.title, systemImage: item.icon)
        }

        if householdGrants.isEmpty {
            Text("Noch keine Inhalte ausgewählt. Alles bleibt privat.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else {
            ForEach(householdGrants) { grant in
                Label(grant.displayName, systemImage: grant.resourceType.icon)
                    .badge(grant.permission.title)
                    .swipeActions {
                        Button("Entfernen", role: .destructive) {
                            grant.revoke()
                            save()
                        }
                    }
            }
        }
    }

    private func save() {
        _ = PersistenceErrorReporter.save(modelContext, operation: "Haushaltsfreigabe speichern")
    }

    private func importAcceptedHousehold(_ metadata: CKShare.Metadata) async {
        guard !households.contains(where: { $0.cloudRecordName == metadata.rootRecordID.recordName }) else { return }
        do {
            let household = try await CloudKitHouseholdSharingService().importAcceptedHousehold(metadata: metadata)
            modelContext.insert(household)
            save()
            selectedHousehold = household
        } catch {
            print("CloudKit household import failed: \(error.localizedDescription)")
        }
    }

    private func sync(_ household: Household) async {
        isSyncing = true
        syncError = nil
        defer { isSyncing = false }
        do {
            try await CloudKitSharedContentService().sync(
                household: household,
                grants: grants,
                todoLists: todoLists,
                todoTasks: todoTasks,
                shoppingLists: shoppingLists,
                shoppingItems: shoppingItems,
                recipeBooks: recipeBooks,
                recipes: recipes,
                ingredients: recipeIngredients,
                steps: recipeSteps,
                memberships: recipeMemberships
            )
        } catch {
            syncError = error.localizedDescription
        }
    }

    private func loadSharedContent(_ household: Household) async {
        isSyncing = true
        syncError = nil
        defer { isSyncing = false }
        do {
            sharedContent = try await CloudKitSharedContentService().fetchSharedContent(for: household)
        } catch {
            syncError = error.localizedDescription
        }
    }
}

// MARK: - HouseholdEditorView

private struct HouseholdEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name des Haushalts", text: $name)
            }
            .navigationTitle("Neuer Haushalt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Anlegen") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.height(190)])
    }

    private func save() {
        let household = Household(name: name)
        modelContext.insert(household)
        guard PersistenceErrorReporter.save(modelContext, operation: "Haushalt anlegen") else { return }
        dismiss()
    }
}
