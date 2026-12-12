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

    /// Felder, die für ein vollständiges Produkt gebraucht werden. Portion und
    /// Packungsgröße liefern den Portionsvorschlag.
    private static let productFields =
        "code,product_name,product_name_de,brands,quantity,serving_size,serving_quantity,product_quantity,nutriments"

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
                value: Self.productFields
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
            throw OpenFoodFactsError.missingNutritionData(product.stub(barcode: normalizedBarcode))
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
            URLQueryItem(name: "fields", value: Self.productFields),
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
    let servingSize: String?
    let servingQuantity: Double?
    let productQuantity: Double?
    let nutriments: Nutriments?

    enum CodingKeys: String, CodingKey {
        case code
        case productName = "product_name"
        case productNameGerman = "product_name_de"
        case brands
        case quantity
        case servingSize = "serving_size"
        case servingQuantity = "serving_quantity"
        case productQuantity = "product_quantity"
        case nutriments
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = try? container.decodeIfPresent(String.self, forKey: .code)
        productName = try? container.decodeIfPresent(String.self, forKey: .productName)
        productNameGerman = try? container.decodeIfPresent(String.self, forKey: .productNameGerman)
        brands = try? container.decodeIfPresent(String.self, forKey: .brands)
        quantity = try? container.decodeIfPresent(String.self, forKey: .quantity)
        servingSize = try? container.decodeIfPresent(String.self, forKey: .servingSize)
        servingQuantity = Self.number(container, .servingQuantity)
        productQuantity = Self.number(container, .productQuantity)
        nutriments = try? container.decodeIfPresent(Nutriments.self, forKey: .nutriments)
    }

    /// Mengenfelder kommen als Zahl oder als Text.
    private static func number(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Double? {
        if let value = try? container.decodeIfPresent(Double.self, forKey: key) { return value }
        if let text = try? container.decodeIfPresent(String.self, forKey: key) {
            return NutritionNumberParser.parse(text)
        }
        return nil
    }

    private var displayName: String? {
        [productNameGerman, productName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    private func isLiquid(name: String) -> Bool {
        (nutriments?.isLiquid ?? false) || LiquidProductDetector.isLiquid(name: name, quantity: quantity)
    }

    /// Name, Marke und Barcode für ein Produkt ohne Nährwerte.
    func stub(barcode: String) -> IncompleteProduct {
        let name = displayName ?? ""
        return IncompleteProduct(
            barcode: barcode,
            name: name,
            brand: brands ?? "",
            unit: isLiquid(name: name) ? "ml" : "g"
        )
    }

    func food(barcode: String) -> NutritionFood? {
        // Ohne Kalorien ist ein Produkt nicht brauchbar; fehlende Makros
        // dürfen dagegen nicht still als 0 erscheinen (siehe `unknownNutrients`).
        guard let name = displayName, let nutriments else { return nil }
        let isLiquid = isLiquid(name: name)
        guard let calories = nutriments.caloriesPer100(isLiquid: isLiquid) else { return nil }

        let protein = nutriments.value("proteins", isLiquid: isLiquid)
        let carbohydrates = nutriments.value("carbohydrates", isLiquid: isLiquid)
        let fat = nutriments.value("fat", isLiquid: isLiquid)
        let sugar = nutriments.value("sugars", isLiquid: isLiquid)
        let fiber = nutriments.value("fiber", isLiquid: isLiquid)
        let saturatedFat = nutriments.value("saturated-fat", isLiquid: isLiquid)
        let salt = nutriments.saltPer100(isLiquid: isLiquid)

        let unknown = [
            ("Eiweiß", protein), ("Kohlenhydrate", carbohydrates), ("Fett", fat),
            ("Zucker", sugar), ("Ballaststoffe", fiber),
            ("Gesättigte Fettsäuren", saturatedFat), ("Salz", salt),
        ].filter { $0.1 == nil }.map(\.0)

        let serving = ServingParser.serving(size: servingSize, quantity: servingQuantity)
        return NutritionFood(
            id: "off-\(barcode)",
            name: name,
            brand: brands ?? "",
            unit: isLiquid ? "ml" : "g",
            caloriesPer100: calories,
            proteinPer100: protein ?? 0,
            carbohydratesPer100: carbohydrates ?? 0,
            fatPer100: fat ?? 0,
            sugarPer100: sugar ?? 0,
            fiberPer100: fiber ?? 0,
            saturatedFatPer100: saturatedFat ?? 0,
            saltPer100: salt ?? 0,
            source: "openFoodFacts",
            barcode: barcode,
            servingAmount: serving?.amount,
            servingLabel: serving?.label,
            packageAmount: productQuantity.flatMap { $0 > 0 ? $0 : nil },
            unknownNutrients: unknown
        )
    }
}

// MARK: - ServingParser

/// Liest die Portionsangabe eines Produkts („45 g“, „1 Riegel (45 g)“, „250 ml“).
enum ServingParser {
    struct Serving: Equatable {
        /// Gramm beziehungsweise Milliliter einer Portion.
        let amount: Double
        /// Bezeichnung für die Anzeige („1 Riegel“), leer bei reiner Mengenangabe.
        let label: String
    }

    static func serving(size: String?, quantity: Double?) -> Serving? {
        let text = size?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let parsedAmount = amount(in: text)
        guard let value = (quantity.flatMap { $0 > 0 ? $0 : nil }) ?? parsedAmount, value <= 5000 else {
            return nil
        }
        return Serving(amount: value, label: label(from: text))
    }

    /// Menge in g/ml aus dem Text; Liter, Zentiliter und Kilogramm werden umgerechnet.
    static func amount(in text: String) -> Double? {
        let pattern = #"(\d+(?:[.,]\d+)?)\s*(kg|g|gr|gramm|l|liter|dl|cl|ml)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let numberRange = Range(match.range(at: 1), in: text),
              let unitRange = Range(match.range(at: 2), in: text),
              let number = NutritionNumberParser.parse(String(text[numberRange])),
              number > 0 else { return nil }
        switch text[unitRange].lowercased() {
        case "kg", "l", "liter": return number * 1000
        case "dl": return number * 100
        case "cl": return number * 10
        default: return number
        }
    }

    /// Text vor der Mengenangabe in Klammern („1 Riegel (45 g)“ wird „1 Riegel“).
    private static func label(from text: String) -> String {
        guard let open = text.firstIndex(of: "(") else { return "" }
        let before = text[..<open].trimmingCharacters(in: .whitespaces)
        // Eine bloße Menge („45 g“) ist keine Bezeichnung.
        let isPureAmount = before.range(
            of: #"^\d+(?:[.,]\d+)?\s*(kg|g|gr|gramm|l|liter|dl|cl|ml)$"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
        return isPureAmount ? "" : before
    }
}

// MARK: - IncompleteProduct

/// Produkt, das Open Food Facts kennt, aber ohne verwertbare Nährwerte.
struct IncompleteProduct: Equatable {
    let barcode: String
    let name: String
    let brand: String
    let unit: String
}

private struct DynamicKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

/// Alle `*_100g`- und `*_100ml`-Werte eines Produkts. Fehlende Werte bleiben
/// `nil` und werden nicht zu 0.
private struct Nutriments: Decodable {
    private let values: [String: Double]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: DynamicKey.self)
        var result: [String: Double] = [:]
        for key in container.allKeys where key.stringValue.hasSuffix("_100g") || key.stringValue.hasSuffix("_100ml") {
            // Manche Produkte liefern Zahlen als Text; beides wird gelesen.
            if let value = try? container.decode(Double.self, forKey: key) {
                result[key.stringValue] = value
            } else if let text = try? container.decode(String.self, forKey: key),
                      let value = NutritionNumberParser.parse(text) {
                result[key.stringValue] = value
            }
        }
        values = result
    }

    /// Wert pro 100 g beziehungsweise 100 ml; Flüssigkeiten bevorzugen `_100ml`.
    func value(_ name: String, isLiquid: Bool) -> Double? {
        let perGram = values["\(name)_100g"]
        let perMilliliter = values["\(name)_100ml"]
        return isLiquid ? perMilliliter ?? perGram : perGram ?? perMilliliter
    }

    var isLiquid: Bool {
        values["energy-kcal_100g"] == nil && values["energy-kj_100g"] == nil
            && (values["energy-kcal_100ml"] != nil || values["energy-kj_100ml"] != nil)
    }

    /// Kalorien; fehlen sie, wird der Brennwert in kJ umgerechnet. Ein Wert
    /// von 0 kcal bei deutlich positivem kJ-Wert gilt als Pflegefehler.
    func caloriesPer100(isLiquid: Bool) -> Double? {
        let kcal = value("energy-kcal", isLiquid: isLiquid)
        let kilojoules = value("energy-kj", isLiquid: isLiquid) ?? legacyEnergy(isLiquid: isLiquid)
        if let kcal, kcal > 0 || (kilojoules ?? 0) < 5 { return kcal }
        guard let kilojoules, kilojoules >= 0 else { return kcal }
        return (kilojoules / Self.kilojoulesPerKilocalorie).rounded(toPlaces: 1)
    }

    /// `energy_100g` ist bei Open Food Facts der Brennwert in kJ.
    private func legacyEnergy(isLiquid: Bool) -> Double? {
        value("energy", isLiquid: isLiquid)
    }

    /// Salz; fehlt es, wird es aus Natrium berechnet (Salz = Natrium × 2,5).
    func saltPer100(isLiquid: Bool) -> Double? {
        if let salt = value("salt", isLiquid: isLiquid) { return salt }
        return value("sodium", isLiquid: isLiquid).map { ($0 * 2.5).rounded(toPlaces: 2) }
    }

    static let kilojoulesPerKilocalorie = 4.184
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let factor = pow(10, Double(places))
        return (self * factor).rounded() / factor
    }
}

// MARK: - Fehler

enum OpenFoodFactsError: LocalizedError {
    case invalidURL
    case httpError
    case notFound
    case invalidResponse
    /// Produkt vorhanden, aber ohne verwertbare Kalorien. Der Rumpf erlaubt,
    /// das Anlegen mit Name, Marke und Barcode vorzubefüllen.
    case missingNutritionData(IncompleteProduct)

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
