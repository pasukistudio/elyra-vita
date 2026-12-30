import SwiftUI

/// Schalter für den Abgleich der Gewohnheiten (#27) und das Löschen vom Server.
/// Der Schalter gilt nur für dieses Gerät, das Löschen für das ganze Konto.
struct HabitSyncSection: View {
    @Bindable var sync: SyncCoordinator
    @State private var confirmingErase = false

    /// Nach jeder Änderung und jedem Abgleich neu fragen, auch wenn es vorher ohne Netz scheiterte.
    private var refreshID: [String] {
        ["\(sync.habitSyncChoice)", "\(sync.isChangingHabitSync)", "\(sync.lastSyncAt?.timeIntervalSince1970 ?? 0)"]
    }

    private var isOn: Binding<Bool> {
        Binding(get: { sync.habitSyncChoice.isOn }, set: { sync.setHabitSync($0) })
    }

    var body: some View {
        Section {
            Toggle("Auf diesem Gerät abgleichen", isOn: isOn)
                .disabled(sync.isHabitSyncLocked)
                // An der Zeile, nicht am Abschnitt: Sonst liefe es je Zeile.
                .task(id: refreshID) { await sync.refreshHabitsOnServer() }
                .alert("Vor dem Löschen konnte nicht alles abgeglichen werden", isPresented: $sync.asksToEraseUnsynced) {
                    Button("Trotzdem löschen", role: .destructive) {
                        Task { await sync.eraseHabits(evenIfUnsynced: true) }
                    }
                    Button("Abbrechen", role: .cancel) {}
                } message: {
                    Text("Haken und Gewohnheiten, die nur auf dem Server liegen, gehen dann verloren. Was auf diesem Gerät ist, bleibt hier.")
                }
            if sync.habitSyncChoice.isOn || sync.habitsOnServer {
                Button(role: .destructive) {
                    confirmingErase = true
                } label: {
                    HStack {
                        Text("Gewohnheiten vom Server löschen")
                        if sync.isChangingHabitSync {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(sync.isHabitSyncLocked)
                .alert("Gewohnheiten vom Server löschen?", isPresented: $confirmingErase) {
                    Button("Vom Server löschen", role: .destructive) {
                        Task { await sync.eraseHabits() }
                    }
                    Button("Abbrechen", role: .cancel) {}
                } message: {
                    Text(eraseMessage)
                }
            }
            if let message = sync.habitSyncMessage {
                Text(message.text)
                    .font(.footnote)
                    .foregroundStyle(message.isError ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            }
        } header: {
            Text("Gewohnheiten")
        } footer: {
            Text(footer)
        }
    }

    private var eraseMessage: String {
        let text = "Der Abgleich endet auf allen deinen Geräten. Was auf diesem Gerät ist, bleibt hier. Auf anderen Geräten bleibt, was dort schon gespeichert ist. Das Löschen auf dem Server lässt sich nicht rückgängig machen."
        return sync.habitSyncChoice.isOn
            ? text
            // Zuerst: Bei großer Schrift muss man für das Ende des Textes blättern.
            : "Der Abgleich ist hier aus: Gewohnheiten und Haken, die nur auf dem Server liegen, gehen verloren.\n\n\(text)"
    }

    /// Vor dem Einschalten steht hier auch, was mit gleichen Gewohnheiten
    /// geschieht: Wer die Frage abgelehnt hat, schaltet nur noch hier ein.
    private var footer: String {
        let privacy = "Nur du siehst deine Gewohnheiten, dein Haushalt nicht. Messwerte aus Apple Health bleiben auf diesem Gerät."
        if sync.habitSyncChoice.isOn {
            return "\(privacy) Schaltest du aus, bleibt der letzte Stand in deinem Konto gespeichert, bis du ihn vom Server löschst."
        }
        var parts = [privacy, "Beim ersten Abgleich: \(HabitSyncConsent.mergeNotice)"]
        if sync.habitSyncChoice == .erasedElsewhere {
            parts.insert("Du hast deine Gewohnheiten auf einem anderen Gerät vom Server gelöscht. Der Abgleich ist deshalb aus. Auf diesem Gerät ist alles noch da.", at: 0)
        } else if sync.habitsOnServer {
            parts.insert("Auf diesem Gerät ist der Abgleich aus. In deinem Konto sind noch Gewohnheiten gespeichert.", at: 0)
        }
        return parts.joined(separator: "\n\n")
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
            Text("Deine Gewohnheiten und Haken werden dann auf unserem Server in der EU gespeichert und auf allen deinen Geräten angezeigt. Nur du siehst sie. Messwerte aus Apple Health werden nie übertragen.\n\n\(HabitSyncConsent.mergeNotice)\n\nDu kannst den Abgleich hier jederzeit ausschalten und die Gewohnheiten vom Server löschen.")
        }
    }
}
