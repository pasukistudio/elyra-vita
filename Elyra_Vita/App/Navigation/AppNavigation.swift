import Foundation

// MARK: - OverviewRoute

/// Seiten, die auf Heute aufliegen: Mahlzeiten, Verlauf und die Trends.
enum OverviewRoute: Hashable {
    case meals
    case history
    /// Trend eines Werts. `fromHistory`: aus dem Verlauf geöffnet, nicht von
    /// einer Karte auf Heute; davon hängt der Zoom-Übergang ab.
    case trend(HealthTrendMetric, range: HealthTrendRange, fromHistory: Bool)
}

// MARK: - AppNavigation

/// Gewählter Tab und die Seiten darin. Als Werte statt fester Ziele, damit ein
/// Ziel von außen (Mitteilung) sichtbar öffnet: Bliebe dort eine Unterseite
/// offen, sähe es aus, als passiere nichts.
struct AppNavigation: Equatable {
    /// Wird nicht gespeichert; die App beginnt immer auf Heute.
    var section: AppSection = .overview
    var overview: [OverviewRoute] = []
    var tasks: [TodoList] = []
    var shopping: [ShoppingList] = []

    /// Zeigt einen Bereich von Anfang an. Die anderen Tabs bleiben, wie sie sind.
    mutating func open(_ target: AppSection) {
        section = target
        switch target {
        case .overview: overview.removeAll()
        case .tasks: tasks.removeAll()
        case .shopping: shopping.removeAll()
        // Gewohnheiten hat keine Unterseiten, Rezepte ist kein Ziel von außen.
        case .habits, .recipes: break
        }
    }

    /// Öffnet eine Seite auf Heute.
    mutating func show(_ route: OverviewRoute) {
        overview.append(route)
    }
}
