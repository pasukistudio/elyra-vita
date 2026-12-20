import SwiftUI

// MARK: - TodoListOrderView

/// „Listen ordnen“: Aufgabenlisten mit Griffen umsortieren wie die Listen in
/// „Erinnerungen“. Jede Änderung gilt sofort; „Fertig“ schließt nur. Dazu
/// alle Listen auf einmal ein- oder ausklappen. Beides nur auf diesem Gerät.
struct TodoListOrderView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(TodoListLayout.orderKey) private var order = ""
    @AppStorage(TodoListLayout.collapsedKey) private var collapsed = ""

    /// Alle Aufgabenlisten in der Grundreihenfolge (neueste oben).
    let lists: [TodoList]

    private var ordered: [TodoList] {
        TodoListLayout.ordered(lists, order: TodoListLayout.decode(order), id: \.id)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    let rows = ordered
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, list in
                        row(list)
                            .accessibilityActions {
                                if index > 0 { Button("Nach oben") { move(list, by: -1) } }
                                if index < rows.count - 1 { Button("Nach unten") { move(list, by: 1) } }
                            }
                    }
                    .onMove { source, destination in
                        order = TodoListLayout.encode(TodoListLayout.moving(rows.map(\.id), from: source, to: destination))
                    }
                } footer: {
                    Text("Ziehe eine Liste an den Griffen an ihren Platz. Gilt nur auf diesem Gerät.")
                }

                Section {
                    Button("Alle einklappen", systemImage: "chevron.up") {
                        collapsed = TodoListLayout.encode(lists.map(\.id))
                    }
                    .disabled(allCollapsed)
                    Button("Alle aufklappen", systemImage: "chevron.down") {
                        collapsed = ""
                    }
                    .disabled(noneCollapsed)
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Listen ordnen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                        .accessibilityIdentifier("todoListOrder.done")
                }
            }
        }
    }

    private func row(_ list: TodoList) -> some View {
        HStack(spacing: VitaSpacing.medium) {
            VitaIconTile(systemImage: "checklist", color: VitaPalette.tasks, size: 28)
            Text(list.name)
                .fixedSize(horizontal: false, vertical: true)
            SharedListBadge(listID: list.id)
        }
        .accessibilityElement(children: .combine)
    }

    private var collapsedIDs: Set<UUID> {
        Set(TodoListLayout.decode(collapsed)).intersection(lists.map(\.id))
    }

    private var allCollapsed: Bool {
        collapsedIDs.count == lists.count
    }

    private var noneCollapsed: Bool {
        collapsedIDs.isEmpty
    }

    private func move(_ list: TodoList, by offset: Int) {
        order = TodoListLayout.encode(TodoListLayout.moving(ordered.map(\.id), id: list.id, by: offset))
    }
}
