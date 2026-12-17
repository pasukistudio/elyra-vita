import SwiftUI

// MARK: - AppSection

/// Die vier Hauptbereiche der Tab-Navigation und der abgesetzte Erfassen-Tab.
enum AppSection: String, CaseIterable, Identifiable {
    // MARK: - Tab-Bereiche

    case overview
    case nutrition
    case planning
    case analysis
    /// Kein eigener Bereich: öffnet das Blatt „Erfassen“.
    case capture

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
            return "Essen"

        case .planning:
            return "Planen"

        case .analysis:
            return "Analyse"

        case .capture:
            return "Erfassen"
        }
    }

    // MARK: - Tab-Symbol

    var icon: String {
        switch self {
        case .overview:
            return "sun.max.fill"

        case .nutrition:
            return "fork.knife"

        case .planning:
            return "checklist"

        case .analysis:
            return "chart.xyaxis.line"

        case .capture:
            return "plus"
        }
    }
}

// MARK: - FoodArea

/// Die beiden Bereiche im Tab „Essen“.
enum FoodArea: String, CaseIterable, Identifiable {
    case diary
    case recipes

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .diary: "Tagebuch"
        case .recipes: "Rezepte"
        }
    }
}
