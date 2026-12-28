import SwiftUI

// MARK: - ShoppingItemRow

/// Ein Einkaufsartikel als Listenzeile: Ein Tipp legt ihn in den Wagen, die
/// Menge steht rechts (bei sehr großer Schrift darunter).
struct ShoppingItemRow: View {
    let item: ShoppingListItem
    /// Ein Tipp öffnet das Bearbeiten statt abzuhaken.
    var isEditing = false
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    private var amount: String {
        "\(VitaFormat.amount(item.quantity)) \(item.unit)"
    }

    var body: some View {
        VitaCheckRow(
            title: item.name,
            isDone: item.isCompleted,
            spokenDetails: item.note.isEmpty ? amount : "\(amount), \(item.note)",
            spokenState: item.isCompleted ? "im Wagen" : "offen",
            onEdit: isEditing ? onEdit : nil,
            onToggle: onToggle
        ) {
            if !item.note.isEmpty {
                Text(item.note)
                    .font(.subheadline)
                    .foregroundStyle(VitaPalette.quietText)
            }
        } trailing: {
            Text(amount)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(VitaPalette.quietText)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button(
                item.isCompleted ? "Offen" : "Im Wagen",
                systemImage: item.isCompleted ? "arrow.uturn.backward" : "checkmark",
                action: onToggle
            )
            .tint(.green)
        }
        .swipeActions(allowsFullSwipe: false) {
            // Ohne Rolle: Sie nähme die Zeile schon vor der Rückfrage heraus, und die Liste stürzt ab.
            Button("Löschen", systemImage: "trash", action: onDelete)
                .tint(.red)
            Button("Bearbeiten", systemImage: "pencil", action: onEdit)
                .tint(Color(light: 0x56646A, dark: 0x56646A))
        }
        .contextMenu {
            Button("Bearbeiten", systemImage: "pencil", action: onEdit)
            Button(
                item.isCompleted ? "Als offen markieren" : "Als erledigt markieren",
                systemImage: item.isCompleted ? "arrow.uturn.backward" : "checkmark",
                action: onToggle
            )
            ShoppingCategoryMenu(item: item)
            ShoppingStapleButton(item: item)
            Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
        }
    }
}
