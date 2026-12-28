import SwiftData
import SwiftUI

// MARK: - ShoppingCategoryMenu

/// Lässt die erkannte Abteilung eines Artikels ändern; die Wahl gilt künftig
/// auch für Artikel mit demselben Namen.
struct ShoppingCategoryMenu: View {
    @Environment(\.modelContext) private var modelContext
    let item: ShoppingListItem

    var body: some View {
        Menu("Abteilung ändern", systemImage: "arrow.left.arrow.right") {
            ForEach(ShoppingCategory.allCases) { category in
                Button {
                    set(category)
                } label: {
                    Label(category.title, systemImage: category.icon)
                }
            }
            Divider()
            Button("Automatisch erkennen", systemImage: "wand.and.stars") {
                set(nil)
            }
        }
    }

    private func set(_ category: ShoppingCategory?) {
        ShoppingListEditing.setCategory(category, for: item, in: modelContext)
        PersistenceErrorReporter.save(modelContext, operation: "Abteilung ändern")
    }
}

// MARK: - ShoppingStapleButton

/// Merkt einen Artikel als Dauerartikel oder nimmt ihn wieder zurück.
struct ShoppingStapleButton: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var history: [ShoppingListItemHistory]
    let item: ShoppingListItem

    private var isStaple: Bool {
        let key = ShoppingText.key(item.name)
        return history.contains { $0.listID == item.listID && ShoppingText.key($0.name) == key && $0.isStaple }
    }

    var body: some View {
        Button(
            isStaple ? "Nicht mehr als Dauerartikel" : "Als Dauerartikel merken",
            systemImage: isStaple ? "pin.slash" : "pin"
        ) {
            ShoppingListEditing.setStaple(!isStaple, for: item, in: modelContext)
            PersistenceErrorReporter.save(modelContext, operation: "Dauerartikel ändern")
        }
    }
}

// MARK: - ShoppingStapleBar

/// Dauerartikel, die gerade nicht auf der Liste stehen, zum Antippen.
struct ShoppingStapleBar: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.elyraAccentColor) private var accentColor
    let staples: [ShoppingListItemHistory]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(staples) { staple in
                    Button {
                        ShoppingListEditing.addStaple(staple, in: modelContext)
                        PersistenceErrorReporter.save(modelContext, operation: "Dauerartikel hinzufügen")
                    } label: {
                        Label(staple.name, systemImage: "plus")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(accentColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(accentColor)
                    }
                    .buttonStyle(.borderless)
                    .contextMenu {
                        Button("Nicht mehr als Dauerartikel", systemImage: "pin.slash") {
                            ShoppingListEditing.setStaple(false, on: staple, quantity: 1, unit: "Stück")
                            PersistenceErrorReporter.save(modelContext, operation: "Dauerartikel ändern")
                        }
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }
}

// MARK: - QuickShoppingEntry

/// Liest „500 g Tomaten“ oder „2 Zwiebeln“; ohne Zahl gilt ein Stück.
struct QuickShoppingEntry {
    let name: String
    let quantity: Double
    let unit: String

    init(name: String, quantity: Double, unit: String) {
        self.name = name
        self.quantity = quantity
        self.unit = unit
    }

    init(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Ohne Leerzeichen nach der Zahl nur mit Einheit („500g Mehl“), damit
        // Namen wie „7up“ oder „100% Orangensaft“ ganz bleiben.
        let pattern = /^(\d+(?:[.,]\d+)*)(?:\s*(g|kg|ml|l|Stück|Packung)\s+|\s+)(.+)$/
        if let match = trimmed.wholeMatch(of: pattern),
           let value = NutritionNumberParser.parse(String(match.1)) {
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

/// Eingetippter Artikel, der im Blatt Notiz und Einheit bekommt. Das Feld in
/// der Liste wird erst geleert, wenn er gespeichert ist (`onSaved`).
struct ShoppingItemDraft: Identifiable {
    let id = UUID()
    let entry: QuickShoppingEntry
    var onSaved: () -> Void = {}
}
