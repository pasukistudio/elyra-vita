import SwiftUI

private struct ElyraAccentColorKey: EnvironmentKey {
    static let defaultValue: Color = VitaBrand.color
}

extension EnvironmentValues {
    /// Die Akzentfarbe des Profils für Bedienelemente und „Erledigt“.
    var elyraAccentColor: Color {
        get { self[ElyraAccentColorKey.self] }
        set { self[ElyraAccentColorKey.self] = newValue }
    }
}
