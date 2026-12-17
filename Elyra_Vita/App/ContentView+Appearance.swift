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

    /// Akzentfarbe als Systemfarbe (`tint`) für Textknöpfe, Links, Tab-Leiste und
    /// Schalter: bei hellen Farben (Türkis, Orange, eigenes Gelb) so weit
    /// abgedunkelt bzw. im Dunkelmodus aufgehellt, dass Schrift 4,5:1 erreicht.
    /// Flächen mit Schrift darauf nutzen weiter `elyraAccentColor` mit `vitaOnColor`.
    var selectedAccentTint: Color {
        selectedAccentColor.vitaReadable
    }

    /// Ermittelt die Preset- oder eigene Akzentfarbe des Profils.
    var selectedAccentColor: Color {
        guard let settings = userSettings.first else {
            return VitaBrand.color
        }

        let accentColor = AppAccentColor(rawValue: settings.accentColorRawValue)
        // „Blau“ ist die Voreinstellung jedes Profils und steht für die Hausfarbe.
        if accentColor == .blue {
            return VitaBrand.color
        }

        if accentColor == .custom {
            return Color(hexString: settings.customAccentHex)
        }

        return accentColor.color ?? VitaBrand.color
    }
}
