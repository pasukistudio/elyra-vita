import SwiftUI

// MARK: - Fenster an einen optionalen Wert binden

extension Optional {
    /// Für `isPresented:` von Alerts und Rückfragen: `$errorMessage.isPresent` ist
    /// `true`, solange ein Wert gesetzt ist. Schließt das Fenster, fällt der Wert weg.
    nonisolated var isPresent: Bool {
        get { self != nil }
        set { if !newValue { self = nil } }
    }
}

// MARK: - VitaDeleteStyle

/// Lösch-Rückfrage als Aktionsblatt oder als Alert in der Bildmitte.
enum VitaDeleteStyle {
    case dialog
    case alert
}

extension View {
    /// Meldung mit „OK“, solange `message` gesetzt ist.
    func vitaMessageAlert(
        _ title: LocalizedStringKey,
        message: Binding<String?>,
        fallback: String = ""
    ) -> some View {
        alert(title, isPresented: message.isPresent) {
            Button("OK", role: .cancel) { message.wrappedValue = nil }
        } message: {
            Text(message.wrappedValue ?? fallback)
        }
    }

    /// Rückfrage vor dem Löschen, solange `item` gesetzt ist.
    @ViewBuilder
    func vitaDeleteConfirmation<Item, Message: View>(
        _ title: LocalizedStringKey,
        item: Binding<Item?>,
        style: VitaDeleteStyle = .dialog,
        confirmTitle: LocalizedStringKey = "Löschen",
        @ViewBuilder message: @escaping (Item) -> Message,
        delete: @escaping (Item) -> Void
    ) -> some View {
        let actions = { (value: Item) in
            Group {
                Button(confirmTitle, role: .destructive) { delete(value) }
                Button("Abbrechen", role: .cancel) { item.wrappedValue = nil }
            }
        }
        switch style {
        case .dialog:
            confirmationDialog(
                title,
                isPresented: item.isPresent,
                titleVisibility: .visible,
                presenting: item.wrappedValue,
                actions: actions,
                message: message
            )
        case .alert:
            alert(
                title,
                isPresented: item.isPresent,
                presenting: item.wrappedValue,
                actions: actions,
                message: message
            )
        }
    }
}
