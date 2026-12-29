import SwiftUI

// MARK: - AppSection

/// Die fünf Hauptbereiche der Tab-Navigation.
enum AppSection: String, CaseIterable, Identifiable {
    // MARK: - Tab-Bereiche

    case overview
    case habits
    case tasks
    case recipes
    case shopping

    // MARK: - Identifiable

    var id: Self {
        self
    }

    // MARK: - Anzeigename

    var title: LocalizedStringResource {
        switch self {
        case .overview: "Heute"
        case .habits: "Gewohnheiten"
        case .tasks: "Aufgaben"
        case .recipes: "Rezepte"
        case .shopping: "Einkauf"
        }
    }

    // MARK: - Tab-Symbol

    var icon: String {
        switch self {
        case .overview: "sun.max.fill"
        case .habits: "repeat"
        case .tasks: "checklist"
        case .recipes: "book.fill"
        case .shopping: "cart.fill"
        }
    }
}
