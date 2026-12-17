import Foundation

// MARK: - NutritionUnitOption

/// Eine auswählbare Eingabeeinheit für ein Lebensmittel.
///
/// `baseAmount` beschreibt, wie viele Gramm beziehungsweise Milliliter einer
/// Einheit entsprechen. Dadurch bleiben die Nährwerte weiterhin auf 100 g/ml
/// normiert, während die Oberfläche Stückangaben anbieten kann.
struct NutritionUnitOption: Identifiable, Hashable {
    let id: String
    let title: String
    let symbol: String
    let baseAmount: Double
}

// MARK: - NutrientValues

/// Die acht Nährwerte einer Menge, wie ein Tagebucheintrag sie speichert.
struct NutrientValues: Equatable {
    var calories: Double
    var protein: Double
    var carbohydrates: Double
    var fat: Double
    var sugar: Double
    var fiber: Double
    var saturatedFat: Double
    var salt: Double
}

// MARK: - NutritionFood

/// Ein Lebensmittel aus Katalog, Online-Suche oder eigener Sammlung.
///
/// Alle Nährwerte beziehen sich auf 100 g beziehungsweise 100 ml. Jede
/// Quelle vergibt ihre eigenen IDs.
struct NutritionFood: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    let brand: String
    let unit: String
    let pieceWeight: Double?
    let caloriesPer100: Double
    let proteinPer100: Double
    let carbohydratesPer100: Double
    let fatPer100: Double
    let sugarPer100: Double
    let fiberPer100: Double
    let saturatedFatPer100: Double
    let saltPer100: Double
    let source: String
    let barcode: String?
    /// Treffer der Onlinesuche kennen zunächst nur den Namen; die Nährwerte
    /// werden erst beim Auswählen geladen.
    let needsDetails: Bool
    /// Portionsvorschlag der Quelle in g/ml (z. B. 45 für „1 Riegel (45 g)“).
    let servingAmount: Double?
    /// Bezeichnung der Portion („1 Riegel“), leer bei reiner Mengenangabe.
    let servingLabel: String?
    /// Packungsgröße in g/ml, soweit bekannt.
    let packageAmount: Double?
    /// Nährwerte, die die Quelle nicht angibt. Ihre Werte stehen auf 0, gelten
    /// aber als unbekannt und werden in der Oberfläche so gekennzeichnet.
    let unknownNutrients: [String]

    init(
        id: String,
        name: String,
        brand: String,
        unit: String,
        pieceWeight: Double? = nil,
        caloriesPer100: Double,
        proteinPer100: Double,
        carbohydratesPer100: Double,
        fatPer100: Double,
        sugarPer100: Double = 0,
        fiberPer100: Double = 0,
        saturatedFatPer100: Double = 0,
        saltPer100: Double = 0,
        source: String = "local",
        barcode: String? = nil,
        needsDetails: Bool = false,
        servingAmount: Double? = nil,
        servingLabel: String? = nil,
        packageAmount: Double? = nil,
        unknownNutrients: [String] = []
    ) {
        self.id = id
        self.name = name
        self.brand = brand
        self.unit = unit
        self.pieceWeight = pieceWeight
        self.caloriesPer100 = caloriesPer100
        self.proteinPer100 = proteinPer100
        self.carbohydratesPer100 = carbohydratesPer100
        self.fatPer100 = fatPer100
        self.sugarPer100 = sugarPer100
        self.fiberPer100 = fiberPer100
        self.saturatedFatPer100 = saturatedFatPer100
        self.saltPer100 = saltPer100
        self.source = source
        self.barcode = barcode
        self.needsDetails = needsDetails
        self.servingAmount = servingAmount
        self.servingLabel = servingLabel
        self.packageAmount = packageAmount
        self.unknownNutrients = unknownNutrients
    }

    /// ID des Lebensmittels, aus dem der Eintrag stammt, so wie
    /// `from(entry:)` und die Auflösung über Favoriten, eigene Lebensmittel
    /// und Katalog sie liefern.
    static func id(for entry: NutritionEntry) -> String {
        entry.externalFoodID.isEmpty
            ? "entry-\(entry.foodName)-\(entry.date.timeIntervalSince1970)"
            : entry.externalFoodID
    }

    /// Rekonstruiert ein Lebensmittel aus dem gespeicherten Snapshot.
    static func from(entry: NutritionEntry) -> NutritionFood {
        let isPieceEntry = entry.unit == "piece" && entry.pieceWeight > 0
        let amountFactor: Double
        if isPieceEntry {
            amountFactor = max(entry.amount, 0.01) * entry.pieceWeight / 100
        } else if entry.unit == "g" || entry.unit == "ml" {
            amountFactor = max(entry.amount, 0.01) / 100
        } else if entry.unit == "portion" {
            // „Pro 100“ heißt hier: pro 100 Portionen. So rechnet jede Menge
            // anteilig aus dem gespeicherten Wert.
            amountFactor = max(entry.amount, 0.01) / 100
        } else {
            amountFactor = 1
        }

        return NutritionFood(
            id: id(for: entry),
            name: entry.foodName,
            brand: entry.brand,
            unit: isPieceEntry ? "g" : entry.unit,
            pieceWeight: isPieceEntry ? entry.pieceWeight : nil,
            caloriesPer100: entry.calories / amountFactor,
            proteinPer100: entry.proteinGrams / amountFactor,
            carbohydratesPer100: entry.carbohydratesGrams / amountFactor,
            fatPer100: entry.fatGrams / amountFactor,
            sugarPer100: entry.sugarGrams / amountFactor,
            fiberPer100: entry.fiberGrams / amountFactor,
            saturatedFatPer100: entry.saturatedFatGrams / amountFactor,
            saltPer100: entry.saltGrams / amountFactor,
            source: entry.source,
            barcode: entry.source == "openFoodFacts"
                ? entry.externalFoodID.replacingOccurrences(of: "off-", with: "")
                : nil
        )
    }

    // MARK: - Eingabeeinheiten

    /// Einheit, in der die Menge zunächst eingegeben wird. Ältere Favoriten
    /// mit „piece“ als Basis werden in Gramm erfasst.
    var inputUnit: String {
        unit == "piece" ? "g" : unit
    }

    var inputUnitSymbol: String {
        switch inputUnit {
        case "portion": "Portion"
        case "ml": "ml"
        default: "g"
        }
    }

    /// Rezept-Favoriten rechnen in Portionen und starten mit einer Portion,
    /// alles andere mit 100 g/ml.
    var defaultAmount: Double {
        inputUnit == "portion" ? 1 : 100
    }

    var quickAmounts: [Double] {
        inputUnit == "portion" ? [1, 2] : [100, 200]
    }

    /// Liefert die Basis- und – falls sinnvoll – eine Stückeinheit.
    var unitOptions: [NutritionUnitOption] {
        unitOptions(pieceWeight: pieceWeight)
    }

    /// Wie `unitOptions`, mit einem eingegebenen Stückgewicht (Gramm je Stück).
    func unitOptions(pieceWeight: Double?) -> [NutritionUnitOption] {
        let baseUnit = unit == "piece" ? "g" : unit
        if baseUnit == "portion" {
            return [NutritionUnitOption(id: "portion", title: "Portion", symbol: "Portion", baseAmount: 1)]
        }
        var options = [
            NutritionUnitOption(
                id: baseUnit,
                title: NutritionUnitFormatter.title(for: baseUnit),
                symbol: NutritionUnitFormatter.symbol(for: baseUnit),
                baseAmount: 1
            ),
        ]

        // Stück bleibt auch bei gescannten Produkten ohne hinterlegtes
        // Stückgewicht auswählbar. Das Gewicht wird dann im Dialog erfasst.
        options.append(
            NutritionUnitOption(
                id: "piece",
                title: "Stück",
                symbol: "Stück",
                baseAmount: pieceWeight.flatMap { $0 > 0 ? $0 : nil } ?? 1
            )
        )

        if let serving = servingOption {
            options.append(serving)
        }

        return options
    }

    /// Einheit „Portion (45 g)“, falls die Quelle eine Portionsgröße nennt.
    /// Gespeichert wird später in g/ml; die Portion dient nur der Eingabe.
    var servingOption: NutritionUnitOption? {
        guard let servingAmount, servingAmount > 0, unit != "portion" else { return nil }
        let baseSymbol = unit == "ml" ? "ml" : "g"
        let amount = NutritionNumberParser.format(servingAmount)
        let description = servingLabel.flatMap { $0.isEmpty ? nil : $0 }
        return NutritionUnitOption(
            id: "serving",
            title: "Portion",
            symbol: "Portion (\(description.map { "\($0), " } ?? "")\(amount) \(baseSymbol))",
            baseAmount: servingAmount
        )
    }

    /// Wandelt die eingegebene Menge in Gramm beziehungsweise Milliliter um.
    func baseAmount(for amount: Double, unit: String) -> Double {
        let option = unitOptions.first { $0.id == unit } ?? unitOptions[0]
        return amount * option.baseAmount
    }

    /// Faktor auf die Werte je 100 g/ml für eine Menge in `unit`. Zuerst gilt
    /// die Einheit aus `options` (sie kennt ein eingegebenes Stückgewicht).
    func per100Factor(amount: Double, unit: String, options: [NutritionUnitOption]) -> Double {
        options.first { $0.id == unit }.map { amount * $0.baseAmount / 100 }
            ?? baseAmount(for: amount, unit: unit) / 100
    }

    /// Die Nährwerte je 100 g/ml mal `factor`.
    func nutrients(scaledBy factor: Double) -> NutrientValues {
        NutrientValues(
            calories: caloriesPer100 * factor,
            protein: proteinPer100 * factor,
            carbohydrates: carbohydratesPer100 * factor,
            fat: fatPer100 * factor,
            sugar: sugarPer100 * factor,
            fiber: fiberPer100 * factor,
            saturatedFat: saturatedFatPer100 * factor,
            salt: saltPer100 * factor
        )
    }

    // MARK: - Früherer Startkatalog

    /// Die bis zum BLS-Grundkatalog eingebauten Einträge. Gespeicherte Mahlzeiten
    /// und Favoriten verweisen auf ihre IDs; in der Suche stehen sie nicht mehr.

    static let localCatalog: [NutritionFood] = [
        NutritionFood(id: "apple", name: "Apfel", brand: "", unit: "g", pieceWeight: 180,
                      caloriesPer100: 52, proteinPer100: 0.3, carbohydratesPer100: 11.4, fatPer100: 0.2,
                      sugarPer100: 10.4, fiberPer100: 2.4, saturatedFatPer100: 0, saltPer100: 0),
        NutritionFood(id: "banana", name: "Banane", brand: "", unit: "g", pieceWeight: 120,
                      caloriesPer100: 89, proteinPer100: 1.1, carbohydratesPer100: 22.8, fatPer100: 0.3,
                      sugarPer100: 12.2, fiberPer100: 2.6, saturatedFatPer100: 0.1, saltPer100: 0),
        NutritionFood(id: "bread-roll", name: "Weizenbrötchen", brand: "", unit: "g", pieceWeight: 60,
                      caloriesPer100: 270, proteinPer100: 8.5, carbohydratesPer100: 52, fatPer100: 3.2,
                      sugarPer100: 3.5, fiberPer100: 3.2, saturatedFatPer100: 0.5, saltPer100: 1.2),
        NutritionFood(id: "oatmeal", name: "Haferflocken", brand: "", unit: "g",
                      caloriesPer100: 372, proteinPer100: 13.5, carbohydratesPer100: 58.7, fatPer100: 7,
                      sugarPer100: 0.7, fiberPer100: 10, saturatedFatPer100: 1.3, saltPer100: 0.01),
        NutritionFood(id: "rice-cooked", name: "Reis, gekocht", brand: "", unit: "g",
                      caloriesPer100: 130, proteinPer100: 2.7, carbohydratesPer100: 28.2, fatPer100: 0.3,
                      sugarPer100: 0.1, fiberPer100: 0.4, saturatedFatPer100: 0.1, saltPer100: 0),
        NutritionFood(id: "pasta-cooked", name: "Nudeln, gekocht", brand: "", unit: "g",
                      caloriesPer100: 158, proteinPer100: 5.8, carbohydratesPer100: 30.9, fatPer100: 0.9,
                      sugarPer100: 0.6, fiberPer100: 1.8, saturatedFatPer100: 0.2, saltPer100: 0.01),
        NutritionFood(id: "egg", name: "Ei", brand: "", unit: "g", pieceWeight: 60,
                      caloriesPer100: 143, proteinPer100: 12.6, carbohydratesPer100: 0.7, fatPer100: 9.5,
                      sugarPer100: 0.4, fiberPer100: 0, saturatedFatPer100: 3.1, saltPer100: 0.36),
        NutritionFood(id: "milk", name: "Milch 1,5 %", brand: "", unit: "ml",
                      caloriesPer100: 47, proteinPer100: 3.4, carbohydratesPer100: 4.8, fatPer100: 1.5,
                      sugarPer100: 4.8, fiberPer100: 0, saturatedFatPer100: 1, saltPer100: 0.1),
        NutritionFood(id: "yogurt", name: "Naturjoghurt", brand: "", unit: "g",
                      caloriesPer100: 61, proteinPer100: 3.5, carbohydratesPer100: 4.7, fatPer100: 3.3,
                      sugarPer100: 4.7, fiberPer100: 0, saturatedFatPer100: 2.1, saltPer100: 0.1),
        NutritionFood(id: "chicken-breast", name: "Hähnchenbrust", brand: "", unit: "g",
                      caloriesPer100: 110, proteinPer100: 23.1, carbohydratesPer100: 0, fatPer100: 1.2,
                      sugarPer100: 0, fiberPer100: 0, saturatedFatPer100: 0.3, saltPer100: 0.15),
    ]
}

// MARK: - Lebensmittel eines Eintrags

@MainActor
extension NutritionFood {
    /// Das Lebensmittel hinter einem Tagebucheintrag. Für bekannte Lebensmittel
    /// bleiben vollständige Nährwerte und Stückangaben erhalten: zuerst Favorit,
    /// dann eigenes Lebensmittel, dann Katalog; sonst aus dem Eintrag selbst
    /// (ältere Einträge). Der Katalog sollte vorbereitet sein.
    static func resolve(
        _ entry: NutritionEntry, favorites: [FavoriteFood], customFoods: [CustomFood],
        catalog: any FoodCatalog = BLSFoodCatalog.shared
    ) -> NutritionFood {
        if let favorite = favorites.first(where: { $0.id == entry.externalFoodID }) {
            return favorite.nutritionFood
        }
        if let customFood = customFoods.first(where: { $0.nutritionFood.id == entry.externalFoodID }) {
            return customFood.nutritionFood
        }
        return catalog.food(withID: entry.externalFoodID) ?? from(entry: entry)
    }
}
