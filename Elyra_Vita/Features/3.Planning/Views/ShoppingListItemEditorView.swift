import SwiftData
import SwiftUI

// MARK: - ShoppingListItemEditorView

struct ShoppingListItemEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var allItems: [ShoppingListItem]
    @Query private var itemHistory: [ShoppingListItemHistory]

    let listID: UUID
    let item: ShoppingListItem?
    @State private var name: String
    @State private var quantityText: String
    @State private var unit: String
    @State private var note: String

    private let units = ["Stück", "g", "kg", "ml", "l", "Packung"]

    private var nameSuggestions: [String] {
        ShoppingSuggestions.names(
            matching: name,
            listID: listID,
            history: itemHistory,
            items: allItems,
            excluding: item?.id
        )
    }

    init(listID: UUID, item: ShoppingListItem? = nil) {
        self.listID = listID
        self.item = item
        _name = State(initialValue: item?.name ?? "")
        _quantityText = State(initialValue: item.map { Self.number($0.quantity) } ?? "1")
        _unit = State(initialValue: item?.unit ?? "Stück")
        _note = State(initialValue: item?.note ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Artikel") {
                    TextField("Was möchtest du einkaufen?", text: $name)
                    HStack {
                        TextField("Menge", text: $quantityText)
                            .keyboardType(.decimalPad)
                        Picker("Einheit", selection: $unit) {
                            ForEach(units, id: \.self) { Text($0).tag($0) }
                        }
                        .pickerStyle(.menu)
                    }
                    TextField("Notiz (optional)", text: $note)
                }

                if !nameSuggestions.isEmpty {
                    Section("Frühere Einträge") {
                        ForEach(nameSuggestions, id: \.self) { suggestion in
                            Button {
                                name = suggestion
                            } label: {
                                Label(suggestion, systemImage: "clock.arrow.circlepath")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("Artikel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(item == nil ? "Hinzufügen" : "Speichern") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        let quantity = NutritionNumberParser.parse(quantityText) ?? 1

        if let item {
            item.update(name: trimmedName, quantity: max(0, quantity), unit: unit, note: note)
            ShoppingListEditing.remember(trimmedName, listID: listID, in: modelContext)
        } else {
            ShoppingListEditing.add(
                name: trimmedName,
                quantity: max(0, quantity),
                unit: unit,
                note: note,
                to: listID,
                in: modelContext
            )
        }

        if PersistenceErrorReporter.save(modelContext, operation: "Einkaufsartikel speichern") {
            dismiss()
        }
    }

    private static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0 ... 2)))
    }
}
