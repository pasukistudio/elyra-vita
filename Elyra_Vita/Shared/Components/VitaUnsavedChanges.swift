import SwiftUI

// MARK: - Ungespeicherte Eingaben schützen

/// Schützt ein Eingabeblatt vor dem Verlust ungespeicherter Eingaben: Mit
/// Änderungen lässt es sich nicht herunterwischen, und „Abbrechen“ fragt erst
/// nach. Ohne Änderungen schließt beides wie gewohnt, ohne Rückfrage.
///
/// Der Modifier bringt den Knopf „Abbrechen“ selbst mit; er gehört deshalb an
/// den Inhalt im `NavigationStack` des Blatts, das Blatt selbst setzt keinen
/// eigenen Abbrechen-Knopf mehr.
private struct UnsavedChangesGuard: ViewModifier {
    let hasChanges: Bool
    let message: String
    let onCancel: () -> Void

    @State private var confirmsDiscard = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") {
                        if hasChanges { confirmsDiscard = true } else { onCancel() }
                    }
                }
            }
            .interactiveDismissDisabled(hasChanges)
            .confirmationDialog("Änderungen verwerfen?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                Button("Verwerfen", role: .destructive, action: onCancel)
                Button("Weiter bearbeiten", role: .cancel) {}
            } message: {
                Text(message)
            }
    }
}

/// Merkt sich den Stand beim Öffnen und vergleicht ihn mit dem aktuellen.
private struct TrackedChangesGuard<Value: Hashable>: ViewModifier {
    let value: Value
    let message: String
    let onCancel: () -> Void

    @State private var initial: Value?

    func body(content: Content) -> some View {
        content
            .modifier(UnsavedChangesGuard(
                hasChanges: initial.map { $0 != value } ?? false, message: message, onCancel: onCancel
            ))
            .onAppear { if initial == nil { initial = value } }
    }
}

extension View {
    /// Setzt „Abbrechen“, sperrt das Herunterwischen und fragt vor dem
    /// Verwerfen nach, solange `hasChanges` gilt. `onCancel` schließt das Blatt.
    func vitaGuardsUnsavedChanges(
        _ hasChanges: Bool,
        message: String = "Deine Eingaben sind noch nicht gespeichert.",
        onCancel: @escaping () -> Void
    ) -> some View {
        modifier(UnsavedChangesGuard(hasChanges: hasChanges, message: message, onCancel: onCancel))
    }

    /// Wie oben; als geändert gilt, was nicht mehr dem Stand beim Öffnen
    /// entspricht. `value` fasst alle Eingaben des Blatts zusammen.
    func vitaGuardsUnsavedChanges<Value: Hashable>(
        tracking value: Value,
        message: String = "Deine Eingaben sind noch nicht gespeichert.",
        onCancel: @escaping () -> Void
    ) -> some View {
        modifier(TrackedChangesGuard(value: value, message: message, onCancel: onCancel))
    }
}
