import Foundation
import OSLog

// MARK: - StapleFood

/// Häufiges Grundlebensmittel: steht ohne Suchbegriff in der Liste, ist auch
/// unter seinem Alltagsnamen zu finden und bringt ein Stückgewicht mit.
nonisolated struct StapleFood: Sendable {
    let code: String
    /// Alltagsname für die Suche und den Abgleich von Rezeptzutaten.
    let name: String
    var aliases: [String] = []
    var pieceWeight: Double?

    static let all: [StapleFood] = [
        StapleFood(code: "F110100", name: "Apfel", aliases: ["Äpfel"], pieceWeight: 180),
        StapleFood(code: "F503100", name: "Banane", aliases: ["Bananen"], pieceWeight: 120),
        StapleFood(code: "B511000", name: "Weizenbrötchen", aliases: ["Brötchen"], pieceWeight: 60),
        StapleFood(code: "C133000", name: "Haferflocken"),
        StapleFood(code: "C352032", name: "Reis, gekocht", aliases: ["Reis"]),
        StapleFood(code: "E401032", name: "Nudeln, gekocht", aliases: ["Nudeln"]),
        StapleFood(code: "E111100", name: "Ei", aliases: ["Eier"], pieceWeight: 60),
        StapleFood(code: "M111200", name: "Milch 1,5 %", aliases: ["Milch"]),
        StapleFood(code: "M141300", name: "Naturjoghurt", aliases: ["Joghurt"]),
        StapleFood(code: "V416100", name: "Hähnchenbrust"),
    ]
}

// MARK: - BLSFoodCatalog

/// Grundkatalog aus dem Bundeslebensmittelschlüssel (BLS) 4.0 des
/// Max Rubner-Instituts, Lizenz CC BY 4.0.
///
/// Die Datei wird erst beim ersten Bedarf gelesen, für die Suche im Hintergrund.
/// Die früher eingebauten Einträge bleiben über ihre ID auflösbar, damit
/// gespeicherte Mahlzeiten und Favoriten weiter funktionieren; in der Suche
/// stehen sie nicht mehr.
struct BLSFoodCatalog: FoodCatalog {
    static let shared = BLSFoodCatalog(store: BLSIndexStore {
        guard let url = Bundle.main.url(forResource: "BLSCatalog", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try Data(contentsOf: url)
    })

    private static let idPrefix = "bls-"

    private let store: BLSIndexStore

    private init(store: BLSIndexStore) {
        self.store = store
    }

    /// Für Tests mit eigenen Daten.
    init(data: Data) {
        store = BLSIndexStore { data }
    }

    var browseFoods: [NutritionFood] {
        StapleFood.all.compactMap { staple in
            store.index?.record(code: staple.code).map { food($0) }
        }
    }

    /// Die häufigen Grundlebensmittel unter ihrem Alltagsnamen.
    var ingredientFoods: [NutritionFood] {
        StapleFood.all.compactMap { staple in
            store.index?.record(code: staple.code).map { food($0, name: staple.name) }
        }
    }

    func prepare() async {
        await store.load()
    }

    func food(withID id: String) -> NutritionFood? {
        guard id.hasPrefix(Self.idPrefix) else {
            return NutritionFood.localCatalog.first { $0.id == id }
        }
        return store.index?.record(code: String(id.dropFirst(Self.idPrefix.count))).map { food($0) }
    }

    func food(named name: String) -> NutritionFood? {
        store.index?.record(named: name).map { food($0) }
    }

    func search(_ query: String, limit: Int) async -> [NutritionFood] {
        await store.search(query, limit: limit).map { food($0) }
    }

    private func food(_ record: BLSRecord, name: String? = nil) -> NutritionFood {
        let labels = [
            "Kalorien", "Eiweiß", "Kohlenhydrate", "Fett",
            "Zucker", "Ballaststoffe", "Gesättigte Fettsäuren", "Salz",
        ]
        let values = record.values.map { $0 ?? 0 }
        return NutritionFood(
            id: Self.idPrefix + record.code,
            name: name ?? record.name,
            brand: "",
            unit: record.isLiquid ? "ml" : "g",
            pieceWeight: StapleFood.all.first { $0.code == record.code }?.pieceWeight,
            caloriesPer100: values[0],
            proteinPer100: values[1],
            carbohydratesPer100: values[2],
            fatPer100: values[3],
            sugarPer100: values[4],
            fiberPer100: values[5],
            saturatedFatPer100: values[6],
            saltPer100: values[7],
            source: "bls",
            unknownNutrients: zip(labels, record.values).filter { $0.1 == nil }.map(\.0)
        )
    }
}

// MARK: - BLSIndexStore

/// Liest die Katalogdatei einmal und behält den Index im Speicher.
nonisolated final class BLSIndexStore: @unchecked Sendable {
    private let lock = NSLock()
    private let read: @Sendable () throws -> Data
    private var isLoaded = false
    private var loadedIndex: BLSIndex?

    init(read: @escaping @Sendable () throws -> Data) {
        self.read = read
    }

    /// Lädt beim ersten Zugriff; `nil`, wenn die Datei nicht lesbar ist.
    var index: BLSIndex? {
        lock.lock()
        defer { lock.unlock() }
        if !isLoaded {
            isLoaded = true
            do {
                let aliases = Dictionary(
                    uniqueKeysWithValues: StapleFood.all.map { ($0.code, [$0.name] + $0.aliases) }
                )
                loadedIndex = try BLSIndex(data: read(), aliases: aliases)
            } catch {
                Logger(subsystem: "de.pasukistudio.elyra-vita", category: "BLS")
                    .error("Grundkatalog nicht lesbar: \(error.localizedDescription)")
            }
        }
        return loadedIndex
    }

    @concurrent
    func load() async {
        _ = index
    }

    @concurrent
    func search(_ query: String, limit: Int) async -> [BLSRecord] {
        index?.search(query, limit: limit) ?? []
    }
}
