import WidgetKit

/// Schreibt den Stand für die Komplikationen und lädt ihre Zeitleisten neu,
/// wenn sich etwas geändert hat.
enum WatchWidgetPublisher {
    static func update(_ change: (inout WatchWidgetSnapshot) -> Void) {
        if WatchWidgetStorage.update(change) {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}
