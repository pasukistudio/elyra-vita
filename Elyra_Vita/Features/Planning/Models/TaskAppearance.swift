import SwiftUI

// MARK: - TaskAppearance

/// Symbol und Farbe einer Aufgabe: gewählt oder automatisch (leer). Was dieses
/// Gerät nicht kennt, etwa aus einer neueren Version, gilt als automatisch; der
/// gespeicherte Name bleibt dabei stehen.
enum TaskAppearance {
    static func symbol(_ name: String, title: String) -> String {
        HabitSymbols.isAvailable(name) ? name : TaskSymbol.name(for: title)
    }

    /// Gewählte Farbe; nil heißt der feste Ton der Aufgaben.
    static func color(_ name: String) -> Color? {
        HabitColor(rawValue: name)?.color
    }

    /// Auswahl im Blatt: SF-Symbol-Name und Name für VoiceOver. Die häufigsten
    /// zuerst, das Blatt zeigt sie ohne Aufklappen.
    static let commonSymbols: [(name: String, title: String)] = [
        ("sparkles", "Funkeln"), ("fan.floor.fill", "Standventilator"), ("trash.fill", "Mülleimer"),
        ("dishwasher.fill", "Spülmaschine"), ("washer.fill", "Waschmaschine"), ("tshirt.fill", "T-Shirt"),
        ("shower.fill", "Dusche"), ("toilet.fill", "Toilette"), ("bed.double.fill", "Bett"),
        ("frying.pan.fill", "Pfanne"), ("refrigerator.fill", "Kühlschrank"), ("cart.fill", "Einkaufswagen"),
        ("leaf.fill", "Blatt"), ("pawprint.fill", "Pfote"), ("car.fill", "Auto"),
        ("hammer.fill", "Hammer"), ("doc.text.fill", "Dokument"), ("phone.fill", "Telefon"),
    ]

    static let allSymbols: [(name: String, title: String)] = commonSymbols + [
        ("checklist", "Checkliste"), ("calendar", "Kalender"), ("shippingbox.fill", "Paket"),
        ("lightbulb.fill", "Glühbirne"), ("bubbles.and.sparkles.fill", "Seifenblasen"), ("dryer.fill", "Trockner"),
        ("bathtub.fill", "Badewanne"), ("sink.fill", "Waschbecken"), ("oven.fill", "Backofen"),
        ("microwave.fill", "Mikrowelle"), ("fork.knife", "Besteck"), ("cup.and.saucer.fill", "Tasse"),
        ("sofa.fill", "Sofa"), ("cabinet.fill", "Schrank"), ("window.vertical.closed", "Fenster"),
        ("door.left.hand.closed", "Tür"), ("house.fill", "Haus"), ("key.fill", "Schlüssel"),
        ("tree.fill", "Baum"), ("drop.fill", "Tropfen"), ("sun.max.fill", "Sonne"),
        ("snowflake", "Schneeflocke"), ("flame.fill", "Flamme"), ("arrow.3.trianglepath", "Recycling"),
        ("dog.fill", "Hund"), ("cat.fill", "Katze"), ("fish.fill", "Fisch"),
        ("figure.and.child.holdinghands", "Kind"), ("teddybear.fill", "Teddy"), ("backpack.fill", "Rucksack"),
        ("wrench.and.screwdriver.fill", "Werkzeug"), ("paintbrush.fill", "Pinsel"), ("scissors", "Schere"),
        ("bicycle", "Fahrrad"), ("fuelpump.fill", "Zapfsäule"), ("laptopcomputer", "Laptop"),
        ("envelope.fill", "Brief"), ("creditcard.fill", "Karte"), ("banknote.fill", "Geldschein"),
        ("bag.fill", "Tasche"), ("gift.fill", "Geschenk"), ("book.fill", "Buch"),
        ("pills.fill", "Tabletten"), ("cross.case.fill", "Erste Hilfe"), ("bell.fill", "Glocke"),
        ("clock.fill", "Uhr"), ("star.fill", "Stern"), ("heart.fill", "Herz"),
    ]
}

extension TodoTask {
    /// Gewähltes Symbol oder das nach dem Namen.
    var displaySymbol: String {
        TaskAppearance.symbol(symbolName, title: title)
    }

    /// Gewählte Farbe des Symbols; nil heißt der feste Ton der Aufgaben.
    var displayColor: Color? {
        TaskAppearance.color(colorName)
    }
}
