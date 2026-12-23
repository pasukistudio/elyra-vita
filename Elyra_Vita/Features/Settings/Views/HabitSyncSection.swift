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
            Text(footer)
        }
    }

    /// Vor dem Einschalten steht hier auch, was mit gleichen Gewohnheiten
    /// geschieht: Wer die Frage abgelehnt hat, schaltet nur noch hier ein.
    private var footer: String {
        let privacy = "Nur du siehst deine Gewohnheiten, dein Haushalt nicht. Messwerte aus Apple Health bleiben auf diesem Gerät."
        return sync.habitSyncChoice == .on
            ? "\(privacy) Schaltest du den Abgleich aus, bleibt der letzte Stand in deinem Konto gespeichert."
            : "\(privacy)\n\nBeim ersten Abgleich: \(HabitSyncConsent.mergeNotice)"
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
            Text("Deine Gewohnheiten und Haken werden dann auf unserem Server in der EU gespeichert und auf allen deinen Geräten angezeigt. Nur du siehst sie. Messwerte aus Apple Health werden nie übertragen.\n\n\(HabitSyncConsent.mergeNotice)\n\nDen Abgleich kannst du hier jederzeit ausschalten.")
        }
    }
}
