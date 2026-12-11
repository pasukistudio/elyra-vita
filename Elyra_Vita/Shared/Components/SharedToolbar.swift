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

extension View {
    /// Großer Titel in der Leiste mit Untertitel, gleich auf allen Tabs.
    func vitaTabHeader(_ title: String, subtitle: String) -> some View {
        navigationTitle(title)
            .navigationSubtitle(subtitle)
            .toolbarTitleDisplayMode(.inlineLarge)
    }

    /// Großer Titel in der Leiste ohne Untertitel.
    func vitaTabHeader(_ title: String) -> some View {
        navigationTitle(title)
            .toolbarTitleDisplayMode(.inlineLarge)
    }

    /// Umschalter oder Tagesstreifen direkt unter dem Titel.
    func vitaHeaderBar<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        safeAreaBar(edge: .top) {
            VStack(spacing: 6) {
                content()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
        }
    }
}
