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
    /// Großer Titel in einer Zeile mit den Knöpfen, gleich auf allen Tabs.
    /// Er bleibt beim Scrollen stehen und behält seine Größe. Der Systemtitel
    /// wird nur ausgeblendet, damit VoiceOver und „Zurück“ ihn weiter kennen.
    func vitaTabHeader(_ title: String) -> some View {
        navigationTitle(title)
            .toolbarTitleDisplayMode(.inline)
            // Klarer Rand: sonst scheint der Inhalt hinter dem großen Titel durch.
            .scrollEdgeEffectStyle(.hard, for: .top)
            .toolbar(removing: .title)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Text(title)
                        .font(.largeTitle.bold())
                        .lineLimit(1)
                        .fixedSize()
                        // Die Leiste wächst nicht mit; größere Stufen würden abgeschnitten.
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .accessibilityAddTraits(.isHeader)
                }
                .sharedBackgroundVisibility(.hidden)
            }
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
