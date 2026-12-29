import SwiftUI

private struct ElyraAccentColorKey: EnvironmentKey {
    static let defaultValue: Color = VitaBrand.color
}

extension EnvironmentValues {
    /// Die Akzentfarbe des Profils, wie sie gewählt wurde. Für tiefe Karten,
    /// Knöpfe und Links gibt es `vitaAccent`.
    var elyraAccentColor: Color {
        get { self[ElyraAccentColorKey.self] }
        set { self[ElyraAccentColorKey.self] = newValue }
    }
}
