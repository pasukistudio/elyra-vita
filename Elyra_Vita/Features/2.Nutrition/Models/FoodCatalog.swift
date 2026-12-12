import Foundation

// MARK: - FoodCatalog

/// Ein fest mitgelieferter Grundkatalog. Größere Quellen erfüllen dasselbe
/// Protokoll und ersetzen dann den Startkatalog.
protocol FoodCatalog: Sendable {
    /// Einträge, die auch ohne Suchbegriff in der Liste stehen.
    var browseFoods: [NutritionFood] { get }

    /// Löst die ID eines gespeicherten Eintrags oder Favoriten auf.
    func food(withID id: String) -> NutritionFood?

    /// Passende Einträge, beste zuerst.
    func search(_ query: String, limit: Int) -> [NutritionFood]
}

/// Die eingebauten Grundlebensmittel.
struct StarterFoodCatalog: FoodCatalog {
    var browseFoods: [NutritionFood] {
        NutritionFood.localCatalog
    }

    func food(withID id: String) -> NutritionFood? {
        NutritionFood.localCatalog.first { $0.id == id }
    }

    func search(_ query: String, limit: Int) -> [NutritionFood] {
        Array(FoodSearch.ranked(NutritionFood.localCatalog, query: query).prefix(limit))
    }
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
    static func merge(
        query: String,
        own: [NutritionFood],
        cached: [NutritionFood],
        catalog: any FoodCatalog,
        remote: [NutritionFood]
    ) -> [NutritionFood] {
        let groups = [
            FoodSearch.ranked(own, query: query),
            Array(FoodSearch.ranked(cached, query: query).prefix(cacheLimit)),
            catalog.search(query, limit: catalogLimit),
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
