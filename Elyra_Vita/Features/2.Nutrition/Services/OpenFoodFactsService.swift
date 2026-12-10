import Foundation

// MARK: - OpenFoodFactsService

/// Liest Lebensmittel aus Open Food Facts und übersetzt sie in das App-Modell.
///
/// Die App speichert beim späteren Erfassen einen Nährwert-Snapshot. Änderungen
/// an einem externen Produkt verändern dadurch keine alten Ernährungseinträge.
struct OpenFoodFactsService {
    // MARK: - Konfiguration

    private let session: URLSession
    private let decoder: JSONDecoder

    /// Open Food Facts erwartet einen identifizierbaren User-Agent.
    private let userAgent = "ElyraVita/1.0 (pasuki.studio)"

    init(session: URLSession = .shared) {
        self.session = session
        decoder = JSONDecoder()
    }

    // MARK: - Öffentliche Abfragen

    /// Lädt ein Produkt anhand seines standardisierten Barcodes.
    func product(for barcode: String) async throws -> NutritionFood? {
        let normalizedBarcode = barcode.filter(\.isNumber)
        guard !normalizedBarcode.isEmpty else { return nil }

        var components = URLComponents(
            string: "https://world.openfoodfacts.org/api/v3/product/\(normalizedBarcode).json"
        )
        components?.queryItems = [
            URLQueryItem(
                name: "fields",
                value: "code,product_name,product_name_de,brands,quantity,nutriments"
            ),
        ]

        guard let url = components?.url else { throw OpenFoodFactsError.invalidURL }
        let response: ProductResponse
        do {
            response = try await request(url)
        } catch OpenFoodFactsError.notFound {
            // Unbekannte Barcodes beantwortet der Dienst mit Status 404.
            return nil
        }

        // Die aktuelle v3-API liefert `status` als Text (z. B. "success").
        // Für die Produktentscheidung ist das Vorhandensein des Produktobjekts
        // maßgeblich; so bleiben auch ältere Antworten ohne Status kompatibel.
        // `nil` bedeutet ausschließlich: Der Barcode ist in Open Food Facts
        // nicht vorhanden. Ein vorhandenes Produkt ohne ausreichende
        // Nährwerte ist ein eigener Fehler und darf nicht den Fallback zum
        // Anlegen eines neuen Lebensmittels auslösen.
        guard let product = response.product else { return nil }
        guard let food = product.food(barcode: normalizedBarcode) else {
            throw OpenFoodFactsError.missingNutritionData
        }
        return food
    }

    /// Sucht nach Produkten. Der textbasierte Suchdienst ist bei Open Food Facts
    /// derzeit ein Legacy-Endpunkt; der Adapter hält diese Abhängigkeit an einer Stelle.
    func search(_ query: String) async throws -> [NutritionFood] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedQuery.count >= 2 else { return [] }

        do {
            return try await candidateSearch(trimmedQuery)
        } catch {
            if Self.isCancellation(error) { throw CancellationError() }
            // Die alte Suche dient als Rückfall, falls die neue nicht antwortet.
            do {
                return try await legacySearch(trimmedQuery)
            } catch {
                if Self.isCancellation(error) { throw CancellationError() }
                throw OpenFoodFactsError.httpError
            }
        }
    }

    /// Die neue Suche liefert Name, Marke und Packungsgröße, aber keine Nährwerte.
    /// Die Treffer sind deshalb Platzhalter; die Werte lädt die App beim Auswählen.
    private func candidateSearch(_ query: String) async throws -> [NutritionFood] {
        var components = URLComponents(string: "https://search.openfoodfacts.org/search")
        components?.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "page_size", value: "\(Self.candidateCount)"),
            URLQueryItem(name: "fields", value: "code,product_name,product_name_de,brands,quantity"),
            URLQueryItem(name: "langs", value: "de"),
        ]
        guard let url = components?.url else { throw OpenFoodFactsError.invalidURL }
        let response: CandidateResponse = try await request(url)
        return response.hits.compactMap { $0.value?.placeholderFood }
    }

    private static let candidateCount = 15

    private func legacySearch(_ query: String) async throws -> [NutritionFood] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedQuery.count >= 2 else { return [] }

        var components = URLComponents(string: "https://world.openfoodfacts.org/cgi/search.pl")
        components?.queryItems = [
            URLQueryItem(name: "search_terms", value: trimmedQuery),
            URLQueryItem(name: "search_simple", value: "1"),
            URLQueryItem(name: "action", value: "process"),
            URLQueryItem(name: "json", value: "1"),
            URLQueryItem(name: "page_size", value: "20"),
            URLQueryItem(name: "fields", value: "code,product_name,product_name_de,brands,quantity,nutriments"),
        ]

        guard let url = components?.url else { throw OpenFoodFactsError.invalidURL }
        let response: SearchResponse = try await request(url)

        return response.products.compactMap { lossy in
            guard let product = lossy.value, let barcode = product.code, !barcode.isEmpty else { return nil }
            return product.food(barcode: barcode)
        }
    }

    // MARK: - HTTP

    /// Ein abgebrochener Auftrag (z. B. weil weitergetippt wurde) ist kein
    /// Netzfehler und soll still enden.
    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return (error as NSError).domain == NSURLErrorDomain && (error as NSError).code == NSURLErrorCancelled
    }

    private func request<Response: Decodable>(_ url: URL) async throws -> Response {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if Self.isCancellation(error) { throw CancellationError() }
            throw error
        }
        guard let httpResponse = response as? HTTPURLResponse else {
            throw OpenFoodFactsError.httpError
        }
        if httpResponse.statusCode == 404 {
            throw OpenFoodFactsError.notFound
        }
        guard 200 ..< 300 ~= httpResponse.statusCode else {
            throw OpenFoodFactsError.httpError
        }

        do {
            return try decoder.decode(Response.self, from: data)
        } catch {
            throw OpenFoodFactsError.invalidResponse
        }
    }
}

// MARK: - LiquidProductDetector

/// Entscheidet, ob ein Produkt in Millilitern geführt wird.
///
/// Die Packungsangabe gilt zuerst. Nur ohne sie wird der Name geprüft, und
/// zwar wortweise: Getränkebegriffe zählen am Wortende, damit „Schokolade“
/// oder „Wassermelone“ nicht als Flüssigkeit gelten.
enum LiquidProductDetector {
    private static let liquidEndings = [
        "milch", "drink", "getränk", "wasser", "saft", "juice", "cola", "limonade",
        "smoothie", "shake", "sirup", "öl", "oel", "essig",
    ]

    /// Wörter, nach denen nur noch eine Beigabe folgt („in Öl“, „mit Milch“).
    private static let additionMarkers: Set<String> = ["in", "mit", "ohne"]

    static func isLiquid(name: String, quantity: String?) -> Bool {
        if let quantity = quantity?.lowercased() {
            if matches(quantity, unitPattern: "ml|cl|dl|l|liter") {
                return true
            }
            if matches(quantity, unitPattern: "mg|g|kg|gramm") {
                return false
            }
        }

        let words = name.lowercased()
            .split(whereSeparator: { !$0.isLetter })
            .map(String.init)

        return words
            .prefix { !additionMarkers.contains($0) }
            .contains { word in liquidEndings.contains { word.hasSuffix($0) } }
    }

    private static func matches(_ text: String, unitPattern: String) -> Bool {
        text.range(of: "[0-9]\\s*(\(unitPattern))\\b", options: .regularExpression) != nil
    }
}

// MARK: - API-Modelle

private struct ProductResponse: Decodable {
    let product: Product?
}

/// Ein einzelnes unlesbares Produkt soll nicht die ganze Antwort verwerfen.
private struct Lossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

private struct SearchResponse: Decodable {
    let products: [Lossy<Product>]
}

private struct CandidateResponse: Decodable {
    let hits: [Lossy<Candidate>]
}

private struct Candidate: Decodable {
    let code: String?
    let productName: String?
    let productNameGerman: String?
    let brands: [String]?
    let quantity: String?

    enum CodingKeys: String, CodingKey {
        case code
        case productName = "product_name"
        case productNameGerman = "product_name_de"
        case brands
        case quantity
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = try? container.decodeIfPresent(String.self, forKey: .code)
        productName = try? container.decodeIfPresent(String.self, forKey: .productName)
        productNameGerman = try? container.decodeIfPresent(String.self, forKey: .productNameGerman)
        quantity = try? container.decodeIfPresent(String.self, forKey: .quantity)
        // Marken kommen als Liste („xx:kinder“) oder als Text.
        if let list = try? container.decodeIfPresent([String].self, forKey: .brands) {
            brands = list
        } else if let text = try? container.decodeIfPresent(String.self, forKey: .brands) {
            brands = text.split(separator: ",").map(String.init)
        } else {
            brands = nil
        }
    }

    /// Ein Treffer ohne Nährwerte; „needsDetails“ lädt sie beim Auswählen nach.
    var placeholderFood: NutritionFood? {
        let name = [productNameGerman, productName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        guard let code, !code.isEmpty, let name else { return nil }
        let brand = (brands ?? [])
            .map { $0.replacingOccurrences(of: #"^[a-z]{2}:"#, with: "", options: .regularExpression) }
            .map { $0.trimmingCharacters(in: .whitespaces).capitalized }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        return NutritionFood(
            id: "off-\(code)",
            name: name,
            brand: brand,
            unit: LiquidProductDetector.isLiquid(name: name, quantity: quantity) ? "ml" : "g",
            caloriesPer100: 0,
            proteinPer100: 0,
            carbohydratesPer100: 0,
            fatPer100: 0,
            source: "openFoodFacts",
            barcode: code,
            needsDetails: true
        )
    }
}

private struct Product: Decodable {
    let code: String?
    let productName: String?
    let productNameGerman: String?
    let brands: String?
    let quantity: String?
    let nutriments: Nutriments?

    enum CodingKeys: String, CodingKey {
        case code
        case productName = "product_name"
        case productNameGerman = "product_name_de"
        case brands
        case quantity
        case nutriments
    }

    func food(barcode: String) -> NutritionFood? {
        let name = [productNameGerman, productName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        guard let name, let nutriments, nutriments.hasNutritionData else { return nil }

        let isLiquid = nutriments.isLiquid || LiquidProductDetector.isLiquid(name: name, quantity: quantity)

        return NutritionFood(
            id: "off-\(barcode)",
            name: name,
            brand: brands ?? "",
            unit: isLiquid ? "ml" : "g",
            caloriesPer100: nutriments.caloriesPer100(isLiquid: isLiquid),
            proteinPer100: nutriments.proteinPer100(isLiquid: isLiquid),
            carbohydratesPer100: nutriments.carbohydratesPer100(isLiquid: isLiquid),
            fatPer100: nutriments.fatPer100(isLiquid: isLiquid),
            sugarPer100: nutriments.sugarPer100(isLiquid: isLiquid),
            fiberPer100: nutriments.fiberPer100(isLiquid: isLiquid),
            saturatedFatPer100: nutriments.saturatedFatPer100(isLiquid: isLiquid),
            saltPer100: nutriments.saltPer100(isLiquid: isLiquid),
            source: "openFoodFacts",
            barcode: barcode
        )
    }
}

private struct Nutriments: Decodable {
    let energyKcal100g: Double?
    let proteins100g: Double?
    let carbohydrates100g: Double?
    let fat100g: Double?
    let sugars100g: Double?
    let fiber100g: Double?
    let saturatedFat100g: Double?
    let salt100g: Double?
    let energyKcal100ml: Double?
    let proteins100ml: Double?
    let carbohydrates100ml: Double?
    let fat100ml: Double?
    let sugars100ml: Double?
    let fiber100ml: Double?
    let saturatedFat100ml: Double?
    let salt100ml: Double?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Manche Produkte liefern Zahlen als Text; beides wird gelesen.
        func number(_ key: CodingKeys) -> Double? {
            if let value = try? container.decodeIfPresent(Double.self, forKey: key) {
                return value
            }
            if let text = try? container.decodeIfPresent(String.self, forKey: key) {
                return NutritionNumberParser.parse(text)
            }
            return nil
        }
        energyKcal100g = number(.energyKcal100g)
        proteins100g = number(.proteins100g)
        carbohydrates100g = number(.carbohydrates100g)
        fat100g = number(.fat100g)
        sugars100g = number(.sugars100g)
        fiber100g = number(.fiber100g)
        saturatedFat100g = number(.saturatedFat100g)
        salt100g = number(.salt100g)
        energyKcal100ml = number(.energyKcal100ml)
        proteins100ml = number(.proteins100ml)
        carbohydrates100ml = number(.carbohydrates100ml)
        fat100ml = number(.fat100ml)
        sugars100ml = number(.sugars100ml)
        fiber100ml = number(.fiber100ml)
        saturatedFat100ml = number(.saturatedFat100ml)
        salt100ml = number(.salt100ml)
    }

    enum CodingKeys: String, CodingKey {
        case energyKcal100g = "energy-kcal_100g"
        case proteins100g = "proteins_100g"
        case carbohydrates100g = "carbohydrates_100g"
        case fat100g = "fat_100g"
        case sugars100g = "sugars_100g"
        case fiber100g = "fiber_100g"
        case saturatedFat100g = "saturated-fat_100g"
        case salt100g = "salt_100g"
        case energyKcal100ml = "energy-kcal_100ml"
        case proteins100ml = "proteins_100ml"
        case carbohydrates100ml = "carbohydrates_100ml"
        case fat100ml = "fat_100ml"
        case sugars100ml = "sugars_100ml"
        case fiber100ml = "fiber_100ml"
        case saturatedFat100ml = "saturated-fat_100ml"
        case salt100ml = "salt_100ml"
    }

    var isLiquid: Bool {
        energyKcal100g == nil && energyKcal100ml != nil
    }

    func caloriesPer100(isLiquid: Bool) -> Double {
        isLiquid ? energyKcal100ml ?? energyKcal100g ?? 0 : energyKcal100g ?? energyKcal100ml ?? 0
    }

    func proteinPer100(isLiquid: Bool) -> Double {
        isLiquid ? proteins100ml ?? proteins100g ?? 0 : proteins100g ?? proteins100ml ?? 0
    }

    func carbohydratesPer100(isLiquid: Bool) -> Double {
        isLiquid ? carbohydrates100ml ?? carbohydrates100g ?? 0 : carbohydrates100g ?? carbohydrates100ml ?? 0
    }

    func fatPer100(isLiquid: Bool) -> Double {
        isLiquid ? fat100ml ?? fat100g ?? 0 : fat100g ?? fat100ml ?? 0
    }

    func sugarPer100(isLiquid: Bool) -> Double {
        isLiquid ? sugars100ml ?? sugars100g ?? 0 : sugars100g ?? sugars100ml ?? 0
    }

    func fiberPer100(isLiquid: Bool) -> Double {
        isLiquid ? fiber100ml ?? fiber100g ?? 0 : fiber100g ?? fiber100ml ?? 0
    }

    func saturatedFatPer100(isLiquid: Bool) -> Double {
        isLiquid ? saturatedFat100ml ?? saturatedFat100g ?? 0 : saturatedFat100g ?? saturatedFat100ml ?? 0
    }

    func saltPer100(isLiquid: Bool) -> Double {
        isLiquid ? salt100ml ?? salt100g ?? 0 : salt100g ?? salt100ml ?? 0
    }

    var hasNutritionData: Bool {
        [
            energyKcal100g, energyKcal100ml,
            proteins100g, proteins100ml,
            carbohydrates100g, carbohydrates100ml,
            fat100g, fat100ml,
        ].contains { $0 != nil }
    }
}

// MARK: - Fehler

enum OpenFoodFactsError: LocalizedError {
    case invalidURL
    case httpError
    case notFound
    case invalidResponse
    case missingNutritionData

    var errorDescription: String? {
        switch self {
        case .invalidURL: "Die Open-Food-Facts-Adresse ist ungültig."
        case .httpError: "Open Food Facts ist momentan nicht erreichbar."
        case .notFound: "Dieses Produkt wurde nicht gefunden."
        case .invalidResponse: "Open Food Facts hat keine verwertbaren Daten geliefert."
        case .missingNutritionData: "Für dieses Produkt sind keine ausreichenden Nährwerte hinterlegt."
        }
    }
}
