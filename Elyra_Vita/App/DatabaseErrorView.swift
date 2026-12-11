import SwiftUI

// MARK: - DatabaseErrorView

/// Einfache Fehlerseite, wenn die Datenbank nicht geöffnet werden kann.
struct DatabaseErrorView: View {
    let message: String

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .imageScale(.large)
                .foregroundStyle(.orange)
            Text("Die Daten konnten nicht geöffnet werden")
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            Text("Starte die App neu und prüfe, ob auf dem Gerät genug Speicherplatz frei ist. "
                + "Hilft das nicht, aktualisiere die App oder starte das Gerät neu. "
                + "Deine Daten werden dabei nicht gelöscht.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview {
    DatabaseErrorView(message: "Beispielfehler")
}
