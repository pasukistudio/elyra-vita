import Foundation

// Gehört zu iPhone, Uhr und Widgets: hier nur Foundation.

// MARK: - Zahlen

/// Einheitliche Zahlenformate: immer deutsch mit Tausenderpunkt („1.095“),
/// unabhängig von der Region des Geräts. Wasser immer in ml.
nonisolated enum VitaFormat {
    static let locale = Locale(identifier: "de_DE")

    /// Ganze Zahl mit Tausenderpunkt: 1095 → „1.095“.
    static func number(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }

    /// Gerundete Zahl mit Tausenderpunkt: 1094,6 → „1.095“.
    static func number(_ value: Double) -> String {
        number(Int(value.rounded()))
    }

    /// Kommazahl mit fester Stellenzahl: 80,6.
    static func decimal(_ value: Double, digits: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).locale(locale))
    }

    /// Kommazahl mit höchstens `digits` Stellen: 1,5 / 2 / 0,25.
    static func decimal(_ value: Double, upTo digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(0 ... digits)).locale(locale))
    }

    /// Mengen mit höchstens zwei Stellen („1,5“, „2“, „0,25“).
    static func amount(_ value: Double) -> String { decimal(value, upTo: 2) }

    /// Änderung mit Vorzeichen und typografischem Minus: „+0,4“, „−1,2“.
    static func signed(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always()).locale(locale))
            .replacingOccurrences(of: "-", with: "−")
    }

    static func kcal(_ value: Int) -> String { "\(number(value)) kcal" }
    static func kcal(_ value: Double) -> String { "\(number(value)) kcal" }

    /// Wasser: immer Milliliter mit Tausenderpunkt („2.500 ml“).
    static func water(_ milliliters: Int) -> String { "\(number(milliliters)) ml" }

    /// Gramm ohne Nachkommastelle („42 g“).
    static func grams(_ value: Double) -> String { "\(number(value)) g" }

    /// Kilogramm mit einer Nachkommastelle („80,6 kg“).
    static func kilograms(_ value: Double) -> String { "\(decimal(value)) kg" }

    /// „heute“, „gestern“ oder kurz das Datum („9. Dez.“), klein für den Satz.
    static func relativeDay(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "heute" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) { return "gestern" }
        return date.formatted(.dateTime.day().month(.abbreviated).locale(locale))
    }
}
