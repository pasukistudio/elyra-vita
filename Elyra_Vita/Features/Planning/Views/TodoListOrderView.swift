import SwiftUI

// MARK: - TodoListOrderView

/// „Listen ordnen“: Aufgabenlisten mit Griffen umsortieren wie die Listen in
/// „Erinnerungen“. Jede Änderung gilt sofort; „Fertig“ schließt nur.
struct TodoListOrderView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(TodoListLayout.orderKey) private var order = ""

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

    private func move(_ list: TodoList, by offset: Int) {
        order = TodoListLayout.encode(TodoListLayout.moving(ordered.map(\.id), id: list.id, by: offset))
    }
}
