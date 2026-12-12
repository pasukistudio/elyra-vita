import Foundation

// MARK: - FoodProductCache

/// Merkt sich geladene Produkte auf dem Gerät, damit bekannte Barcodes sofort
/// und offline gefunden werden und Open Food Facts weniger belastet wird.
///
/// Der Cache liegt als einzelne JSON-Datei im Caches-Ordner. Er ist
/// wegwerfbar (kann jederzeit neu geladen werden), wird nicht synchronisiert
/// und kein Teil des SwiftData-Schemas. Eine Schemaänderung samt Migration wäre
/// dafür unverhältnismäßig. Ist die Datei unlesbar (z. B. nach einer
/// Modelländerung), beginnt der Cache einfach leer.
actor FoodProductCache {
    // MARK: - Konfiguration

    /// So lange gilt ein gespeichertes Produkt als frisch.
    static let freshness: TimeInterval = 30 * 24 * 3600
    /// Obergrenze der Einträge; die ältesten werden zuerst entfernt.
    static let maximumEntries = 500
    private static let formatVersion = 1

    static let shared = FoodProductCache(fileURL: defaultFileURL)

    static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("FoodProductCache.json")
    }

    // MARK: - Zustand

    private let fileURL: URL
    private let now: @Sendable () -> Date
    private var entries: [String: Entry] = [:]
    private var isLoaded = false

    init(fileURL: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.fileURL = fileURL
        self.now = now
    }

    // MARK: - Zugriff

    /// Liefert das gespeicherte Produkt. Abgelaufene Einträge gibt es nur,
    /// wenn `allowStale` gesetzt ist (z. B. ohne Netz).
    func food(for barcode: String, allowStale: Bool = false) -> NutritionFood? {
        loadIfNeeded()
        guard let entry = entries[Self.key(barcode)] else { return nil }
        let isFresh = now().timeIntervalSince(entry.storedAt) < Self.freshness
        return isFresh || allowStale ? entry.food : nil
    }

    /// Alle gespeicherten Produkte für die Namenssuche, neueste zuerst. Auch
    /// abgelaufene, weil sie ohne Netz ebenfalls gelten.
    func allFoods() -> [NutritionFood] {
        loadIfNeeded()
        return entries.values.sorted { $0.storedAt > $1.storedAt }.map(\.food)
    }

    func store(_ food: NutritionFood, for barcode: String) {
        loadIfNeeded()
        entries[Self.key(barcode)] = Entry(food: food, storedAt: now())
        if entries.count > Self.maximumEntries {
            let overflow = entries.count - Self.maximumEntries
            for key in entries.sorted(by: { $0.value.storedAt < $1.value.storedAt }).prefix(overflow).map(\.key) {
                entries[key] = nil
            }
        }
        persist()
    }

    func removeAll() {
        entries = [:]
        isLoaded = true
        try? FileManager.default.removeItem(at: fileURL)
    }

    var count: Int {
        loadIfNeeded()
        return entries.count
    }

    // MARK: - Datei

    private static func key(_ barcode: String) -> String {
        barcode.filter(\.isNumber)
    }

    private func loadIfNeeded() {
        guard !isLoaded else { return }
        isLoaded = true
        guard let data = try? Data(contentsOf: fileURL),
              let file = try? JSONDecoder().decode(File.self, from: data),
              file.version == Self.formatVersion else { return }
        entries = file.entries
    }

    private func persist() {
        let file = File(version: Self.formatVersion, entries: entries)
        guard let data = try? JSONEncoder().encode(file) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try? data.write(to: fileURL, options: .atomic)
    }

    private struct Entry: Codable {
        let food: NutritionFood
        let storedAt: Date
    }

    private struct File: Codable {
        let version: Int
        let entries: [String: Entry]
    }
}

// MARK: - FoodProductLookup

/// Sucht ein Produkt zuerst im lokalen Cache und erst danach bei Open Food Facts.
struct FoodProductLookup {
    var service = OpenFoodFactsService()
    var cache: FoodProductCache = .shared

    /// `nil`: Der Barcode ist unbekannt. Ohne Netz liefert ein früher geladenes
    /// Produkt auch dann ein Ergebnis, wenn es schon abgelaufen ist.
    func product(for barcode: String) async throws -> NutritionFood? {
        let digits = barcode.filter(\.isNumber)
        guard !digits.isEmpty else { return nil }

        if let cached = await cache.food(for: digits) {
            return cached
        }

        do {
            guard let food = try await service.product(for: digits) else { return nil }
            await cache.store(food, for: digits)
            return food
        } catch {
            // Fehlende Nährwerte und abgebrochene Aufträge sind keine Netzprobleme.
            if OpenFoodFactsService.isCancellation(error) { throw error }
            if case OpenFoodFactsError.missingNutritionData = error { throw error }
            if let stale = await cache.food(for: digits, allowStale: true) {
                return stale
            }
            throw error
        }
    }
}

// MARK: - FoodScanOutcome

/// Ergebnis eines Barcodes im Scanner.
enum FoodScanOutcome: Equatable {
    case food(NutritionFood)
    /// Der Barcode ist nirgends bekannt.
    case unknown(barcode: String)
    /// Bei Open Food Facts bekannt, aber ohne Kalorien.
    case incomplete(IncompleteProduct)

    /// Eigene Lebensmittel mit diesem Barcode haben Vorrang, danach Cache und Netz.
    static func resolve(
        barcode: String,
        ownFood: NutritionFood?,
        lookup: FoodProductLookup
    ) async throws -> FoodScanOutcome {
        if let ownFood { return .food(ownFood) }
        do {
            guard let food = try await lookup.product(for: barcode) else {
                return .unknown(barcode: barcode)
            }
            return .food(food)
        } catch OpenFoodFactsError.missingNutritionData(let product) {
            return .incomplete(product)
        }
    }
}

// MARK: - BarcodeInput

/// Prüft von Hand eingegebene Barcodes.
enum BarcodeInput {
    /// Nur Ziffern; EAN-8 bis GTIN-14 sind 8 bis 14 Stellen lang.
    static func normalized(_ text: String) -> String? {
        let digits = text.filter(\.isNumber)
        guard text.allSatisfy({ $0.isNumber || $0.isWhitespace }),
              (8 ... 14).contains(digits.count) else { return nil }
        return digits
    }
}
