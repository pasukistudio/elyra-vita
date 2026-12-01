import SwiftUI

struct SharedContentDetailView: View {
    let item: SharedContentItem
    @Environment(\.scenePhase) private var scenePhase
    @State private var children: [SharedContentChild] = []
    @State private var errorMessage: String?
    @State private var showingEditor = false
    @State private var editedTitle = ""
    @State private var completedIDs: Set<UUID> = []
    @State private var editingChild: SharedContentChild?
    @State private var editedChildTitle = ""

    var body: some View {
        List {
            Section {
                Label("Geteilt", systemImage: "person.2.fill")
                    .foregroundStyle(.secondary)
                Text(item.permission.title)
                    .foregroundStyle(.secondary)
            }

            Section("Inhalt") {
                if children.isEmpty {
                    Text("Keine Untereinträge vorhanden")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(children) { child in
                        if item.permission == .edit && (child.type == "SharedTodoTask" || child.type == "SharedShoppingItem") {
                            HStack {
                                Button { Task { await toggle(child) } } label: {
                                    Label(child.title, systemImage: completedIDs.contains(child.id) ? "checkmark.circle.fill" : childIcon(child.type))
                                }
                                Spacer()
                                Button {
                                    editedChildTitle = child.title
                                    editingChild = child
                                } label: {
                                    Image(systemName: "pencil")
                                }
                                .accessibilityLabel("Eintrag bearbeiten")
                            }
                            .foregroundStyle(completedIDs.contains(child.id) ? .secondary : .primary)
                        } else {
                            Label(child.title, systemImage: childIcon(child.type))
                        }
                    }
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
            }
        }
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if item.permission == .edit {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Bearbeiten") {
                        editedTitle = item.title
                        showingEditor = true
                    }
                }
            }
        }
        .sheet(isPresented: $showingEditor) {
            NavigationStack {
                Form { TextField("Titel", text: $editedTitle) }
                    .navigationTitle("Bearbeiten")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Abbrechen") { showingEditor = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Sichern") {
                                Task { await saveTitle() }
                            }
                            .disabled(editedTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
            }
            .presentationDetents([.height(190)])
        }
        .task { await loadChildren() }
        .refreshable { await loadChildren() }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                Task { await loadChildren() }
            }
        }
        .sheet(item: $editingChild) { child in
            NavigationStack {
                Form { TextField("Titel", text: $editedChildTitle) }
                    .navigationTitle("Eintrag bearbeiten")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Abbrechen") { editingChild = nil }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Sichern") { Task { await saveChildTitle(child) } }
                                .disabled(editedChildTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
            }
            .presentationDetents([.height(190)])
        }
    }

    private func childIcon(_ type: String) -> String {
        switch type {
        case "SharedTodoTask": "checkmark.circle"
        case "SharedShoppingItem": "cart"
        case "SharedRecipeIngredient": "leaf"
        case "SharedRecipeStep": "list.number"
        default: "circle"
        }
    }

    private func loadChildren() async {
        do {
            children = try await CloudKitSharedContentService().fetchSharedChildren(of: item)
            completedIDs = Set(children.filter(\.isCompleted).map(\.id))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveTitle() async {
        do {
            try await CloudKitSharedContentService().updateTitle(for: item, title: editedTitle)
            showingEditor = false
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func toggle(_ child: SharedContentChild) async {
        let completed = !completedIDs.contains(child.id)
        do {
            try await CloudKitSharedContentService().updateCompletion(for: child, completed: completed)
            if completed {
                completedIDs.insert(child.id)
            } else {
                completedIDs.remove(child.id)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveChildTitle(_ child: SharedContentChild) async {
        do {
            try await CloudKitSharedContentService().updateTitle(for: child, title: editedChildTitle)
            if let index = children.firstIndex(where: { $0.id == child.id }) {
                children[index] = SharedContentChild(title: editedChildTitle, type: child.type, recordID: child.recordID, isCompleted: child.isCompleted)
            }
            editingChild = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
