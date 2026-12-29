import SwiftUI

// MARK: - VitaEditHeader

/// Überschrift einer Liste mit dem Textknopf „Bearbeiten“. Solange er an ist,
/// öffnet ein Tipp auf eine Zeile ihr Änderungsblatt, statt sie abzuhaken.
struct VitaEditHeader: View {
    let title: String
    @Binding var isEditing: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            // Der Knopf bleibt 44 pt hoch, die Überschrift braucht trotzdem
            // nicht mehr Platz als andere.
            HStack {
                titleText.fixedSize()
                Spacer(minLength: VitaSpacing.medium)
                button.fixedSize()
            }
            .padding(.vertical, -10)
            VStack(alignment: .leading, spacing: 0) {
                titleText
                button
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .textCase(nil)
    }

    private var titleText: some View {
        Text(title)
            .font(.title3.bold())
            .foregroundStyle(Color.primary)
            .accessibilityAddTraits(.isHeader)
    }

    private var button: some View {
        Button {
            withAnimation(.snappy) { isEditing.toggle() }
        } label: {
            Text(isEditing ? "Fertig" : "Bearbeiten")
                .font(.body.weight(isEditing ? .semibold : .regular))
                .foregroundStyle(.tint)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - VitaRowActions

extension View {
    /// Bearbeiten und Löschen einer Listenzeile: beim Wischen und bei langem Drücken.
    func vitaRowActions(edit: (() -> Void)? = nil, delete: @escaping () -> Void) -> some View {
        contextMenu {
            if let edit { Button("Bearbeiten", systemImage: "pencil", action: edit) }
            Button("Löschen", systemImage: "trash", role: .destructive, action: delete)
        }
        .swipeActions(allowsFullSwipe: false) {
            // Ohne Rolle: Sie nähme die Zeile schon vor der Rückfrage heraus, und die Liste stürzt ab.
            Button("Löschen", systemImage: "trash", action: delete)
                .tint(.red)
            if let edit {
                Button("Bearbeiten", systemImage: "pencil", action: edit)
                    .tint(Color(light: 0x56646A, dark: 0x56646A))
            }
        }
    }
}

// MARK: - VitaDeleteSection

/// Letzter Abschnitt eines Änderungsblatts: „Löschen“, damit es auch ohne
/// Wischen zu finden ist.
struct VitaDeleteSection: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Section {
            Button(role: .destructive, action: action) {
                Label(title, systemImage: "trash")
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
        }
    }
}

#Preview("Bearbeiten") {
    @Previewable @State var isEditing = false
    List {
        Section {
            Text("Dehnen").vitaRowActions(edit: {}, delete: {})
        } header: {
            VitaEditHeader(title: "Heute noch offen", isEditing: $isEditing)
        }
        VitaDeleteSection(title: "Gewohnheit löschen") {}
    }
}
