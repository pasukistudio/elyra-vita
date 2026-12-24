import WidgetKit

/// Schreibt den Stand für die Komplikationen und lädt nur die neu, deren Teil
/// sich geändert hat.
enum WatchWidgetPublisher {
    static func update(_ change: (inout WatchWidgetSnapshot) -> Void) {
        var changed: [String] = []
        let isSaved = WatchWidgetStorage.update { snapshot in
            let old = snapshot
            change(&snapshot)
            changed = WatchWidgetKind.changed(from: old, to: snapshot)
        }
        guard isSaved else { return }
        for kind in changed { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
        if changed.contains(WatchWidgetKind.habits) {
            WidgetCenter.shared.invalidateRelevance(ofKind: WatchWidgetKind.habits)
        }
    }
}
