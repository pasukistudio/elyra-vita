import SwiftData
import SwiftUI

// MARK: - ShoppingListSection

/// Eine Einkaufsliste direkt auf der Planungsseite: abhaken und tippen, ohne
/// die Liste erst zu öffnen.
struct ShoppingListSection: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.elyraAccentColor) private var accentColor
    @Query private var history: [ShoppingListItemHistory]

    let list: ShoppingList
    let items: [ShoppingListItem]
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var newItem = ""

    private var sortedItems: [ShoppingListItem] {
        items.sorted {
            if $0.isCompleted != $1.isCompleted {
                return !$0.isCompleted
            }
            if $0.sortOrder != $1.sortOrder {
                return $0.sortOrder < $1.sortOrder
            }
            return $0.createdAt < $1.createdAt
        }
    }

    var body: some View {
        Section {
            NavigationLink {
                ShoppingListDetailView(list: list)
            } label: {
                HStack {
                    Text(list.name).font(.title3.weight(.bold))
                    Spacer()
                    Text("\(items.filter { !$0.isCompleted }.count) offen")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .swipeActions {
                Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
                Button("Bearbeiten", systemImage: "pencil", action: onEdit)
            }
            .contextMenu {
                Button("Bearbeiten", systemImage: "pencil", action: onEdit)
                Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
            }

            HStack {
                TextField("Neuer Artikel, z. B. 500 g Tomaten", text: $newItem)
                    .submitLabel(.done)
                    .onSubmit(add)
                Button(action: add) {
                    Image(systemName: "plus.circle.fill").font(.title2)
                }
                .buttonStyle(.borderless)
                .disabled(newItem.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("Artikel zu \(list.name) hinzufügen")
            }

            ForEach(sortedItems) { item in
                Button { toggle(item) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(item.isCompleted ? accentColor : .secondary)
                        Text(item.name)
                            .strikethrough(item.isCompleted)
                            .foregroundStyle(item.isCompleted ? .secondary : .primary)
                        Spacer()
                        Text("\(item.quantity.formatted(.number.precision(.fractionLength(0 ... 2)))) \(item.unit)")
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .swipeActions {
                    Button("Löschen", systemImage: "trash", role: .destructive) {
                        modelContext.delete(item)
                        PersistenceErrorReporter.save(modelContext, operation: "Einkaufsartikel löschen")
                    }
                }
            }
        }
    }

    private func toggle(_ item: ShoppingListItem) {
        item.update(isCompleted: !item.isCompleted)
        PersistenceErrorReporter.save(modelContext, operation: "Einkaufsartikel aktualisieren")
    }

    private func add() {
        let entry = QuickShoppingEntry(newItem)
        guard !entry.name.isEmpty else { return }

        modelContext.insert(ShoppingListItem(
            listID: list.id,
            name: entry.name,
            quantity: entry.quantity,
            unit: entry.unit,
            sortOrder: (items.map(\.sortOrder).max() ?? -1) + 1
        ))
        let known = history.first {
            $0.listID == list.id && $0.name.localizedCaseInsensitiveCompare(entry.name) == .orderedSame
        }
        if let known {
            known.markUsed()
        } else {
            modelContext.insert(ShoppingListItemHistory(listID: list.id, name: entry.name))
        }
        list.updatedAt = .now
        if PersistenceErrorReporter.save(modelContext, operation: "Einkaufsartikel speichern") {
            newItem = ""
        }
    }
}

// MARK: - QuickShoppingEntry

/// Liest „500 g Tomaten“ oder „2 Zwiebeln“; ohne Zahl gilt ein Stück.
struct QuickShoppingEntry {
    let name: String
    let quantity: Double
    let unit: String

    init(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = /^(\d+(?:[.,]\d+)?)\s*(?:(g|kg|ml|l|Stück)\s+)?(.+)$/
        if let match = trimmed.wholeMatch(of: pattern),
           let value = Double(match.1.replacingOccurrences(of: ",", with: ".")) {
            quantity = value
            unit = match.2.map(String.init) ?? "Stück"
            name = String(match.3).trimmingCharacters(in: .whitespaces)
        } else {
            quantity = 1
            unit = "Stück"
            name = trimmed
        }
    }
}
