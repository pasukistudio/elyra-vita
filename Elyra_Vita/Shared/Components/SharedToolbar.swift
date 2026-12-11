import PasukiUI
import SwiftUI

// MARK: - SharedToolbar

/// Aktionen, die im Plus-Menü der jeweiligen App-Seite angeboten werden.
enum SharedToolbarAction: String, CaseIterable, Identifiable {
    // MARK: - Aktionen

    case meal
    case water
    case weight
    case breakfast
    case lunch
    case dinner
    case snack

    // MARK: - Identifiable

    var id: Self {
        self
    }

    // MARK: - Seitenkonfiguration

    /// Aktionen für die Übersicht.
    static var overview: [Self] {
        [.meal, .water, .weight]
    }

    /// Aktionen für den Ernährungsbereich.
    static var nutrition: [Self] {
        [.breakfast, .lunch, .dinner, .snack, .water]
    }

    // MARK: - Darstellung

    var title: String {
        switch self {
        case .meal:
            "Mahlzeit erfassen"
        case .water:
            "Wasser hinzufügen"
        case .weight:
            "Gewicht erfassen"
        case .breakfast:
            "Frühstück erfassen"
        case .lunch:
            "Mittagessen erfassen"
        case .dinner:
            "Abendessen erfassen"
        case .snack:
            "Snack erfassen"
        }
    }

    var systemImage: String {
        switch self {
        case .meal, .breakfast, .lunch, .dinner, .snack:
            "fork.knife"
        case .water:
            "drop"
        case .weight:
            "scalemass"
        }
    }
}

// MARK: - SharedToolbar

/// Gemeinsame Toolbar: Profil links, seitenabhängiges Plus-Menü rechts. Titel und Tagesnavigation stehen im Inhalt.
struct SharedToolbar: ToolbarContent {
    // MARK: - Daten und Aktionen

    let menuActions: [SharedToolbarAction]
    let onMenuAction: (SharedToolbarAction) -> Void
    let onSettings: () -> Void

    // MARK: - Toolbar-Inhalt

    var body: some ToolbarContent {
        // Linke Seite: Profil und Einstellungen.
        ToolbarItem(placement: .topBarLeading) {
            Button(action: onSettings) {
                Image(systemName: "person.crop.circle")
            }
            .accessibilityLabel("Profil und Einstellungen")
        }

        // Rechte Seite: die für den Bereich konfigurierten Aktionen.
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                ForEach(menuActions) { action in
                    Button {
                        onMenuAction(action)
                    } label: {
                        Label(action.title, systemImage: action.systemImage)
                    }
                    .accessibilityIdentifier("toolbar.action.\(action.rawValue)")
                }
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("Eintrag hinzufügen")
            .accessibilityIdentifier("toolbar.addMenu")
        }
    }
}
