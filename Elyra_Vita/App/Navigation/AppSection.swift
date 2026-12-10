import SwiftUI

// MARK: - AppSection

/// Die fünf Hauptbereiche der Tab-Navigation.
enum AppSection: String, CaseIterable, Identifiable {
    // MARK: - Tab-Bereiche

    case overview
    case nutrition
    case planning
    case recipes
    case analysis

    // MARK: - Identifiable

    var id: Self {
        self
    }

    // MARK: - Anzeigename

    var title: LocalizedStringResource {
        switch self {
        case .overview:
            return "Heute"

        case .nutrition:
            return "Ernährung"

        case .planning:
            return "Planung"

        case .recipes:
            return "Rezepte"

        case .analysis:
            return "Analyse"
        }
    }

    // MARK: - Tab-Symbol

    var icon: String {
        switch self {
        case .overview:
            return "house"

        case .nutrition:
            return "fork.knife"

        case .planning:
            return "calendar.badge.checkmark"

        case .recipes:
            return "book.closed.fill"

        case .analysis:
            return "chart.xyaxis.line"
        }
    }
}
