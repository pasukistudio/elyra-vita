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
    /// Titel wie in Apples Fitness-App: oben groß in einer Zeile mit den
    /// Knöpfen, beim Scrollen klein in der Mitte.
    func vitaTabHeader(_ title: String) -> some View {
        modifier(VitaTabHeader(title: title))
    }

    /// Umschalter oder Tagesstreifen unter dem Titel. Die Seite setzt ihn mit
    /// `VitaRootHeader` an den Anfang ihres Inhalts, damit er mitscrollt.
    func vitaRootHeader<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        environment(\.vitaRootHeader, AnyView(VStack(spacing: 6) { content() }))
    }
}

/// Systemtitel `.inlineLarge`: oben groß links in der Zeile der Knöpfe, beim
/// Scrollen blendet das System ihn weich in den kleinen Titel in der Mitte über.
/// Ein selbst gebauter Titel als `ToolbarItem` lässt sich dagegen nur hart
/// umschalten, weil Änderungen am Inhalt der Leiste nicht animiert werden.
private struct VitaTabHeader: ViewModifier {
    let title: String

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .toolbarTitleDisplayMode(.inlineLarge)
            // Weicher Verlauf statt fester Leiste mit Trennlinie.
            .scrollEdgeEffectStyle(.soft, for: .top)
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
