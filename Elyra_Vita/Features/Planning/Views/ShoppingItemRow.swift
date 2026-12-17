import SwiftUI

// MARK: - ShoppingItemRow

/// Ein Einkaufsartikel als Listenzeile: Kreis hakt ab, Tipp auf den Text öffnet
/// das Bearbeiten, Menge rechts.
struct ShoppingItemRow: View {
    let item: ShoppingListItem
    /// Notiz, Wischen nach rechts sowie Abhaken und Löschen im Kontextmenü;
    /// nur in der Liste selbst, nicht auf der Planungsseite.
    var showsDetails = false
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: VitaSpacing.medium) {
            VitaCheckButton(isOn: item.isCompleted, label: item.name, action: onToggle)
                .font(.title3)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .fixedSize(horizontal: false, vertical: true)
                    .strikethrough(item.isCompleted)
                    .foregroundStyle(item.isCompleted ? .secondary : .primary)
                if showsDetails, !item.note.isEmpty {
                    Text(item.note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text("\(VitaFormat.amount(item.quantity)) \(item.unit)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onEdit)
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if showsDetails {
                Button(
                    item.isCompleted ? "Offen" : "Erledigt",
                    systemImage: item.isCompleted ? "arrow.uturn.backward" : "checkmark",
                    action: onToggle
                )
                .tint(.green)
            }
        }
        .swipeActions {
            Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
                .tint(.red)
            Button("Bearbeiten", systemImage: "pencil", action: onEdit)
                .tint(.blue)
        }
        .contextMenu {
            Button("Bearbeiten", systemImage: "pencil", action: onEdit)
            if showsDetails {
                Button(
                    item.isCompleted ? "Als offen markieren" : "Als erledigt markieren",
                    systemImage: item.isCompleted ? "arrow.uturn.backward" : "checkmark",
                    action: onToggle
                )
            }
            ShoppingCategoryMenu(item: item)
            ShoppingStapleButton(item: item)
            if showsDetails {
                Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
            }
        }
    }
}
