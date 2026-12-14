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

/// Das System lässt den kleinen Titel bei `.inlineLarge` links stehen, deshalb
/// wechselt die Leiste hier selbst zwischen beiden Darstellungen.
private struct VitaTabHeader: ViewModifier {
    let title: String
    @State private var isScrolled = false

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .toolbarTitleDisplayMode(.inline)
            // Gescrollt zeigt das System seinen Titel selbst klein in der Mitte.
            .toolbar(removing: isScrolled ? nil : .title)
            .toolbar {
                if !isScrolled {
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
            // Klarer Rand: sonst scheint der Inhalt hinter dem Titel durch.
            .scrollEdgeEffectStyle(.hard, for: .top)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 24
            } action: { _, scrolled in
                isScrolled = scrolled
            }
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
