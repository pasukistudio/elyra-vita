import SwiftUI

/// Schalter für den Abgleich der Gewohnheiten (#27), jederzeit umzulegen.
struct HabitSyncSection: View {
    let sync: SyncCoordinator

    private var isOn: Binding<Bool> {
        Binding(get: { sync.habitSyncChoice == .on }, set: { sync.setHabitSync($0) })
    }

    var body: some View {
        Section {
            Toggle("Gewohnheiten abgleichen", isOn: isOn)
        } footer: {
            Text("Nur du siehst deine Gewohnheiten, dein Haushalt nicht. Messwerte aus Apple Health bleiben auf diesem Gerät. Schaltest du den Abgleich aus, bleibt der letzte Stand in deinem Konto gespeichert.")
        }
    }
}

/// Fragt einmal je Konto und Gerät, ob Gewohnheiten abgeglichen werden sollen,
/// sobald der Server sie kennt. Danach entscheidet nur noch der Schalter.
struct HabitSyncQuestion: ViewModifier {
    let sync: SyncCoordinator
    let isActive: Bool

    private var isPresented: Binding<Bool> {
        // Schließt sich mit der Antwort; ohne Antwort bleibt der Abgleich aus.
        Binding(get: { isActive && sync.habitsAvailable && sync.habitSyncChoice == .undecided }, set: { _ in })
    }

    func body(content: Content) -> some View {
        content.alert("Gewohnheiten abgleichen?", isPresented: isPresented) {
            Button("Abgleichen") { sync.setHabitSync(true) }
            Button("Nicht jetzt", role: .cancel) { sync.setHabitSync(false) }
        } message: {
            Text("Deine Gewohnheiten und Haken werden dann auf unserem Server in der EU gespeichert und auf allen deinen Geräten angezeigt. Nur du siehst sie. Messwerte aus Apple Health werden nie übertragen.\n\nHast du dieselben Gewohnheiten schon auf mehreren Geräten angelegt, erscheinen sie vorerst doppelt. Du kannst das hier jederzeit ändern.")
        }
    }
}
