import SwiftData
import SwiftUI

// MARK: - ShoppingListItemEditorView

struct ShoppingListItemEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.elyraAccentColor) private var accentColor
    @Query private var allItems: [ShoppingListItem]
    @Query private var itemHistory: [ShoppingListItemHistory]

    let listID: UUID
    let item: ShoppingListItem?
    private let onSaved: () -> Void
    @State private var name: String
    @State private var quantityText: String
    @State private var unit: String
    @State private var note: String

    @State private var askToDelete = false

    private let units = ["Stück", "g", "kg", "ml", "l", "Packung"]

    /// Eine Einheit aus einem Rezept (z. B. „EL“) bleibt wählbar.
    private var unitOptions: [String] {
        units.contains(unit) ? units : units + [unit]
    }

    private var nameSuggestions: [String] {
        ShoppingSuggestions.names(
            matching: name,
            listID: listID,
            history: itemHistory,
            items: allItems,
            excluding: item?.id
        )
    }

    /// `entry`: schon Eingetipptes für einen neuen Artikel.
    init(
        listID: UUID, item: ShoppingListItem? = nil, entry: QuickShoppingEntry? = nil,
        onSaved: @escaping () -> Void = {}
    ) {
        self.listID = listID
        self.item = item
        self.onSaved = onSaved
        _name = State(initialValue: item?.name ?? entry?.name ?? "")
        _quantityText = State(initialValue: Self.number(item?.quantity ?? entry?.quantity ?? 1))
        _unit = State(initialValue: item?.unit ?? entry?.unit ?? "Stück")
        _note = State(initialValue: item?.note ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: VitaSpacing.medium) {
                        VitaIconTile(systemImage: "cart.fill", color: VitaPalette.shopping, size: 40)
                        TextField("Was möchtest du einkaufen?", text: $name)
                            .font(.title3.weight(.semibold))
                    }
                    .padding(.vertical, VitaSpacing.xxSmall)
                    TextField("Notiz (optional)", text: $note)
                }

                Section("Menge") {
                    HStack {
                        TextField("Menge", text: $quantityText)
                            .keyboardType(.decimalPad)
                            .font(.title3.weight(.semibold).monospacedDigit())
                        Stepper("Menge ändern", onIncrement: { step(1) }, onDecrement: { step(-1) })
                            .labelsHidden()
                    }
                    if parsedQuantity == nil {
                        Text("Bitte eine Menge größer als 0 eingeben.")
                            .font(.footnote)
                            .foregroundStyle(Color.red.vitaReadable)
                    }
                    VitaFlowLayout {
                        ForEach(unitOptions, id: \.self) { option in
                            Button {
                                withAnimation(.snappy) { unit = option }
                            } label: {
                                VitaChip(title: option, isSelected: unit == option, tint: accentColor)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Einheit \(option)")
                            .accessibilityAddTraits(unit == option ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, VitaSpacing.xxSmall)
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

                if item != nil {
                    VitaDeleteSection(title: "Artikel löschen") { askToDelete = true }
                }
            }
            .vitaDeleteConfirmation("Artikel löschen?", item: deletion, style: .alert) { item in
                Text("\"\(item.name)\" wird dauerhaft aus dieser Liste entfernt.")
            } delete: { item in
                modelContext.delete(item)
                PersistenceErrorReporter.save(modelContext, operation: "Einkaufsartikel löschen")
                dismiss()
            }
            .navigationTitle(item == nil ? "Neuer Artikel" : "Artikel")
            .navigationBarTitleDisplayMode(.inline)
            .vitaGuardsUnsavedChanges(tracking: [name, quantityText, unit, note]) { dismiss() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(item == nil ? "Hinzufügen" : "Speichern") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || parsedQuantity == nil)
                }
            }
        }
    }

    /// Die eingegebene Menge; nil, wenn sie fehlt oder nicht größer als 0 ist.
    private var parsedQuantity: Double? {
        guard let value = NutritionNumberParser.parse(quantityText), value > 0 else { return nil }
        return value
    }

    private var deletion: Binding<ShoppingListItem?> {
        Binding(get: { askToDelete ? item : nil }, set: { if $0 == nil { askToDelete = false } })
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, let quantity = parsedQuantity else { return }

        if let item {
            item.update(name: trimmedName, quantity: quantity, unit: unit, note: note)
            ShoppingListEditing.remember(trimmedName, listID: listID, in: modelContext)
        } else {
            ShoppingListEditing.add(
                name: trimmedName,
                quantity: quantity,
                unit: unit,
                note: note,
                to: listID,
                in: modelContext
            )
        }

        if PersistenceErrorReporter.save(modelContext, operation: "Einkaufsartikel speichern") {
            onSaved()
            dismiss()
        }
    }

    /// Plus/Minus: Stück und Packung in Einern, Gramm und Milliliter in 50ern,
    /// Kilo und Liter in halben.
    private func step(_ direction: Double) {
        let current = NutritionNumberParser.parse(quantityText) ?? 0
        let size: Double = switch unit {
        case "g", "ml": 50
        case "kg", "l": 0.5
        default: 1
        }
        let next = current + direction * size
        // Nicht auf 0 oder darunter: ein Artikel ohne Menge ergibt keinen Sinn.
        guard next > 0 else { return }
        quantityText = Self.number(next)
    }

    private static func number(_ value: Double) -> String {
        VitaFormat.amount(value)
    }
}
