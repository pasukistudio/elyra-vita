import SwiftUI

private struct ElyraAccentColorKey: EnvironmentKey {
    static let defaultValue: Color = .teal
}

extension EnvironmentValues {
    /// Die Akzentfarbe des Profils für Bedienelemente und „Erledigt“.
    var elyraAccentColor: Color {
        get { self[ElyraAccentColorKey.self] }
        set { self[ElyraAccentColorKey.self] = newValue }
    }
}
