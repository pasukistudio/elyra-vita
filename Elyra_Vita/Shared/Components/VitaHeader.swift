import SwiftUI

// MARK: - Einheitliche Kopfzeile

/// Profil-Knopf, auf jedem Tab an derselben Stelle ganz rechts.
struct ProfileToolbarItem: ToolbarContent {
    let action: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button(action: action) {
                Image(systemName: "person.crop.circle")
            }
            .accessibilityLabel("Profil und Einstellungen")
            .accessibilityIdentifier("toolbar.profile")
        }
    }
}

extension EnvironmentValues {
    /// Umschalter oder Tagesstreifen der Tab-Seite.
    @Entry var vitaRootHeader: AnyView?
}

extension View {
    /// Großer Titel, gleich auf allen Tabs; beim Scrollen wandert er in die Leiste.
    func vitaTabHeader(_ title: String) -> some View {
        navigationTitle(title)
            .toolbarTitleDisplayMode(.large)
    }

    /// Umschalter oder Tagesstreifen unter dem Titel. Die Seite setzt ihn mit
    /// `VitaRootHeader` an den Anfang ihres Inhalts, damit er mitscrollt.
    func vitaRootHeader<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        environment(\.vitaRootHeader, AnyView(VStack(spacing: 6) { content() }))
    }
}

/// Der Seitenkopf als erstes Element eines `ScrollView`.
struct VitaRootHeader: View {
    @Environment(\.vitaRootHeader) private var header

    var body: some View {
        if let header { header }
    }
}

/// Der Seitenkopf als erster Abschnitt einer `List`.
struct VitaRootHeaderSection: View {
    @Environment(\.vitaRootHeader) private var header

    var body: some View {
        if let header {
            Section { header }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
        }
    }
}
