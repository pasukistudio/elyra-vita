import Foundation

/// Passendes Symbol zu einer Aufgabe, am Namen erkannt. Nur Schmuck: Nichts
/// davon wird gespeichert, ohne Treffer gibt es das allgemeine Symbol.
enum TaskSymbol {
    static let fallback = "checklist"

    /// Der erste Treffer gilt, deshalb steht Genaueres oben.
    private static let table: [(symbol: String, words: [String])] = [
        ("dishwasher.fill", ["spülmaschine", "geschirr", "abwasch"]),
        ("washer.fill", ["wäsche", "waschmaschine", "waschen", "bügeln", "trockner"]),
        ("trash.fill", ["müll", "abfall", "tonne", "altpapier", "altglas"]),
        ("refrigerator.fill", ["kühlschrank", "gefrier"]),
        ("bed.double.fill", ["bett", "schlafzimmer"]),
        ("shower.fill", ["bad ", "badezimmer", "dusche", "handtüch", "toilette", "klo "]),
        ("fan.floor.fill", ["saugen", "staubsaug"]),
        ("leaf.fill", ["pflanze", "gießen", "garten", "rasen", "hecke", "blumen"]),
        ("frying.pan.fill", ["küche", "kochen", "herd", "backofen"]),
        ("lightbulb.fill", ["glühbirne", "lampe"]),
        ("cart.fill", ["einkauf", "kaufen", "besorgen"]),
        ("shippingbox.fill", ["paket"]),
        ("car.fill", ["auto", "tanken", "reifen", "tüv"]),
        ("pawprint.fill", ["hund", "katze"]),
        ("phone.fill", ["anruf", "telefon"]),
        ("calendar", ["termin"]),
        ("doc.text.fill", ["rechnung", "steuer", "antrag", "brief", "angebot"]),
        ("hammer.fill", ["aufbauen", "anbringen", "reparieren", "schrauben", "streichen"]),
        ("sparkles", ["putzen", "wischen", "aufräumen", "staub", "fenster"]),
    ]

    static func name(for title: String) -> String {
        // Leerzeichen am Ende, damit „Bad“ passt, „Badminton“ aber nicht.
        let text = title.lowercased() + " "
        return table.first { $0.words.contains(where: text.contains) }?.symbol ?? fallback
    }
}
