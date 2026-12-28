import PasukiUI
import SwiftUI

extension ContentView {
    /// Übersetzt die gespeicherte Auswahl in ein SwiftUI-Farbschema.
    var preferredColorScheme: ColorScheme? {
        guard let rawValue = userSettings.first?.appearanceRawValue,
              let appearance = PasukiAppearance(rawValue: rawValue)
        else {
            return nil
        }

        return appearance.colorScheme
    }

    /// Akzentfarbe des Profils mit Karte, Ring, Knopf und Link.
    var selectedAccent: VitaAccent {
        VitaAccent(profile: userSettings.first)
    }
}
