import Foundation

// MARK: - FoodCatalog

/// Ein fest mitgelieferter Grundkatalog.
protocol FoodCatalog: Sendable {
    /// Einträge, die auch ohne Suchbegriff in der Liste stehen.
    var browseFoods: [NutritionFood] { get }

    /// Häufige Lebensmittel unter Alltagsnamen, zum Abgleich von Rezeptzutaten.
    var ingredientFoods: [NutritionFood] { get }

    /// Liest den Katalog vorab ein, ohne die Oberfläche aufzuhalten.
    func prepare() async

    /// Löst die ID eines gespeicherten Eintrags oder Favoriten auf.
    func food(withID id: String) -> NutritionFood?

    /// Das Lebensmittel mit genau diesem Namen.
    func food(named name: String) -> NutritionFood?

    /// Passende Einträge, beste zuerst.
    func search(_ query: String, limit: Int) async -> [NutritionFood]
}

// MARK: - FoodOrigin

/// Herkunft eines Treffers, wie sie in der Liste steht.
enum FoodOrigin: Equatable {
    case own
    case basic
    case openFoodFacts
    case recipe

    var title: String {
        switch self {
        case .own: "Eigenes"
        case .basic: "Grundnahrungsmittel"
        case .openFoodFacts: "Open Food Facts"
        case .recipe: "Rezept"
        }
    }

    /// `nil`, wenn sich die Herkunft nicht sicher sagen lässt.
    init?(food: NutritionFood, catalog: any FoodCatalog) {
        switch food.source {
        case "custom": self = .own
        case "bls": self = .basic
        case "openFoodFacts": self = .openFoodFacts
        case "recipe": self = .recipe
        // „local“ ist auch der Standardwert älterer Einträge.
        case "local" where catalog.food(withID: food.id) != nil: self = .basic
        default: return nil
        }
    }
}

// MARK: - FoodSearchResults

/// Führt die Quellen der Suche in fester Rangfolge zusammen: eigene
/// Lebensmittel, lokaler Produkt-Cache, Grundkatalog, Open Food Facts.
/// Innerhalb einer Quelle stehen die besten Treffer vorn.
enum FoodSearchResults {
    static let cacheLimit = 10
    static let catalogLimit = 30

    /// - Parameter remote: Treffer der Onlinesuche; ihre Reihenfolge und
    ///   Auswahl bestimmt der Dienst.
    /// - Parameter catalog: Treffer des Grundkatalogs, bereits nach Güte sortiert.
    static func merge(
        query: String,
        own: [NutritionFood],
        cached: [NutritionFood],
        catalog: [NutritionFood],
        remote: [NutritionFood]
    ) -> [NutritionFood] {
        let groups = [
            FoodSearch.ranked(own, query: query),
            Array(FoodSearch.ranked(cached, query: query).prefix(cacheLimit)),
            Array(catalog.prefix(catalogLimit)),
            remote,
        ]

        var seenIDs = Set<String>()
        // Eigene Lebensmittel ersetzen das Produkt mit demselben Barcode,
        // auch wenn ihr Name nicht zum Suchbegriff passt.
        var seenBarcodes = Set(own.compactMap(\.barcode))
        var result = groups[0].filter { seenIDs.insert($0.id).inserted }

        for food in groups.dropFirst().joined() {
            if let barcode = food.barcode, !seenBarcodes.insert(barcode).inserted { continue }
            if seenIDs.insert(food.id).inserted {
                result.append(food)
            }
        }
        return result
    }
}
