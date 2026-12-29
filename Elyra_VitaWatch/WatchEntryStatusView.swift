import SwiftUI

/// Rückmeldung nach dem Eintragen von Wasser oder Gewicht: wartet aufs iPhone,
/// gespeichert oder abgelehnt.
struct WatchEntryStatusView: View {
    let feedback: WatchSaveFeedback
    /// „Neue Menge“, „Neuer Wert“: zurück zur Eingabe, solange es noch wartet.
    let againTitle: String
    /// So lange steht „Gespeichert“.
    let confirmationSeconds: Double
    /// Nur bei Wasser.
    var undo: (() -> Void)?
    let close: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                if feedback.showsRejection {
                    rejected
                } else if feedback.lastSavedConfirmed {
                    saved
                } else {
                    waiting
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private var rejected: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .font(.largeTitle)
            .foregroundStyle(VitaTone.amber.text)
            .accessibilityHidden(true)
        Text("Nicht übernommen")
            .font(.headline)
        Button("Zurück", action: close)
            .buttonStyle(.watch(.quiet))
    }

    @ViewBuilder
    private var saved: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 52))
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, VitaTone.done.solid)
            .accessibilityHidden(true)
        Text("Gespeichert")
            .font(.headline)
            .task {
                try? await Task.sleep(for: .seconds(confirmationSeconds))
                close()
            }
        if let undo {
            Button("Rückgängig", action: undo)
                .buttonStyle(.watch(.quiet))
        }
    }

    @ViewBuilder
    private var waiting: some View {
        Label("Wartet aufs iPhone", systemImage: "iphone.radiowaves.left.and.right")
            .font(.headline)
            .symbolEffect(.pulse)
        Text("Geht raus, sobald das iPhone da ist.")
            .font(.footnote)
            .foregroundStyle(VitaPalette.quietText)
            .fixedSize(horizontal: false, vertical: true)
        if let undo {
            Button("Rückgängig", action: undo)
                .buttonStyle(.watch(.quiet))
        }
        Button(againTitle, action: close)
            .buttonStyle(.watch(.quiet))
    }
}
