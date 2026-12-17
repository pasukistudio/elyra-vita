import Foundation

struct ImportedRecipe {
    var title = ""
    var note = ""
    var category = ""
    var imageURL = ""
    var servings = 2
    var prepMinutes = 0
    var ingredients: [ImportedIngredient] = []
    var steps: [String] = []
}

struct ImportedIngredient {
    var amount: String
    var unit: String
    var name: String
}

enum RecipeImportError: LocalizedError {
    case invalidURL
    case noRecipeFound
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .invalidURL: "Die URL ist ungültig."
        case .noRecipeFound: "Auf dieser Seite wurde kein strukturiertes Rezept gefunden."
        case .invalidResponse: "Die Rezeptseite konnte nicht geladen werden."
        }
    }
}

/// Bricht den Abruf ab, sobald mehr als `limit` Bytes ankommen.
private final class SizeLimitDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let limit: Int
    private let lock = NSLock()
    private var received = 0
    private var didExceed = false

    init(limit: Int) {
        self.limit = limit
    }

    var exceeded: Bool {
        lock.withLock { didExceed }
    }

    func urlSession(
        _: URLSession,
        dataTask _: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        if response.expectedContentLength > Int64(limit) {
            lock.withLock { didExceed = true }
            completionHandler(.cancel)
        } else {
            completionHandler(.allow)
        }
    }

    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let tooBig = lock.withLock {
            received += data.count
            if received > limit { didExceed = true }
            return didExceed
        }
        if tooBig { dataTask.cancel() }
    }
}

struct RecipeImportService {
    /// Zeitlimit einer Importanfrage in Sekunden.
    static let requestTimeout: TimeInterval = 15
    /// Größte angenommene Seite (5 MB).
    static let maxResponseBytes = 5 * 1024 * 1024
    /// Längste übernommene Dauer (ein Jahr); größere Angaben werden gekappt.
    static let maxPrepMinutes = 525_600

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func importRecipe(from rawURL: String) async throws -> ImportedRecipe {
        guard let url = URL(string: rawURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "http" || url.scheme == "https"
        else {
            throw RecipeImportError.invalidURL
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = Self.requestTimeout
        request.setValue("Elyra Vita Recipe Import/1.0", forHTTPHeaderField: "User-Agent")
        let limiter = SizeLimitDelegate(limit: Self.maxResponseBytes)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: limiter)
        } catch {
            // Wird die Seite wegen der Größe abgebrochen, ist das eine ungültige Antwort.
            if limiter.exceeded { throw RecipeImportError.invalidResponse }
            throw error
        }
        guard !limiter.exceeded,
              data.count <= Self.maxResponseBytes,
              let httpResponse = response as? HTTPURLResponse,
              (200 ..< 300).contains(httpResponse.statusCode),
              httpResponse.value(forHTTPHeaderField: "Content-Type")?
              .lowercased()
              .trimmingCharacters(in: .whitespaces)
              .hasPrefix("text/html") == true,
              let html = String(data: data, encoding: .utf8)
        else {
            throw RecipeImportError.invalidResponse
        }

        guard let recipe = parseRecipe(from: html) else { throw RecipeImportError.noRecipeFound }
        return recipe
    }

    private func parseRecipe(from html: String) -> ImportedRecipe? {
        let pattern = #"(?is)<script[^>]*type\s*=\s*["']application/ld\+json["'][^>]*>(.*?)</script>"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(html.startIndex ..< html.endIndex, in: html)

        for match in expression.matches(in: html, range: range) {
            guard let jsonRange = Range(match.range(at: 1), in: html),
                  let data = html[jsonRange].data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) else { continue }
            if let recipe = findRecipe(in: json) {
                return recipe
            }
        }
        return nil
    }

    private func findRecipe(in value: Any) -> ImportedRecipe? {
        if let dictionary = value as? [String: Any] {
            if let type = dictionary["@type"] as? String, type.lowercased().contains("recipe") {
                return makeRecipe(from: dictionary)
            }
            if let types = dictionary["@type"] as? [String],
               types.contains(where: { $0.lowercased().contains("recipe") }) {
                return makeRecipe(from: dictionary)
            }
            for child in dictionary.values {
                if let recipe = findRecipe(in: child) {
                    return recipe
                }
            }
        } else if let array = value as? [Any] {
            for child in array {
                if let recipe = findRecipe(in: child) {
                    return recipe
                }
            }
        }
        return nil
    }

    private func makeRecipe(from dictionary: [String: Any]) -> ImportedRecipe {
        var result = ImportedRecipe()
        result.title = string(dictionary["name"])
        result.note = string(dictionary["description"])
        result.category = string(dictionary["recipeCategory"])
        result.imageURL = imageString(dictionary["image"])
        // Seiten liefern auch 0 oder „500 Gramm“; mehr als 50 Portionen lässt die App nicht zu.
        result.servings = min(max(firstInteger(in: string(dictionary["recipeYield"])) ?? 2, 1), 50)
        result.prepMinutes = parseMinutes(string(dictionary["totalTime"]))
            ?? parseMinutes(string(dictionary["prepTime"]))
            ?? 0

        if let rawIngredients = dictionary["recipeIngredient"] as? [String] {
            result.ingredients = rawIngredients.map(parseIngredient)
        }
        result.steps = instructionStrings(dictionary["recipeInstructions"])
        return result
    }

    private func instructionStrings(_ value: Any?) -> [String] {
        if let text = value as? String {
            let cleaned = text.htmlDecoded.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? [] : [cleaned]
        }
        if let values = value as? [Any] {
            return values.flatMap { instructionStrings($0) }
        }
        if let dictionary = value as? [String: Any] {
            // Ein Abschnitt („HowToSection“) enthält seine Schritte als Liste.
            if let steps = dictionary["itemListElement"] {
                return instructionStrings(steps)
            }
            return instructionStrings(dictionary["text"] ?? dictionary["name"])
        }
        return []
    }

    /// Einheiten, die als solche erkannt werden. Alles andere gehört zum Namen
    /// („1 große Zwiebel“).
    private static let knownUnits: Set<String> = [
        "g", "kg", "mg", "ml", "cl", "dl", "l", "el", "tl", "prise", "prisen", "msp", "bund", "stück",
        "stk", "pck", "päckchen", "packung", "dose", "dosen", "zehe", "zehen", "scheibe", "scheiben",
        "tasse", "tassen", "becher", "handvoll", "glas", "gläser", "stange", "stangen", "zweig", "zweige",
        "tbsp", "tsp", "cup", "cups", "oz", "lb", "pinch",
    ]

    private func parseIngredient(_ value: String) -> ImportedIngredient {
        let cleaned = value.htmlDecoded
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = normalizeFractions(cleaned)
        let pattern = #"^([\d][\d\s.,\/-]*|[.][\d]+)\s*([A-Za-zÄÖÜäöüß.]+)?\s*(.*)$"#
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(
                  in: normalized,
                  range: NSRange(normalized.startIndex ..< normalized.endIndex, in: normalized)
              ),
              let amountRange = Range(match.range(at: 1), in: normalized) else {
            return ImportedIngredient(amount: "", unit: "", name: cleaned)
        }

        let amount = String(normalized[amountRange]).trimmingCharacters(in: .whitespaces)
        let word = Range(match.range(at: 2), in: normalized).map { String(normalized[$0]) }
        let rest = Range(match.range(at: 3), in: normalized)
            .map { String(normalized[$0]).trimmingCharacters(in: .whitespaces) } ?? ""

        if let word, Self.knownUnits.contains(word.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))) {
            let name = rest.isEmpty ? word : rest
            return ImportedIngredient(amount: amount, unit: rest.isEmpty ? "" : word, name: name)
        }
        let name = [word, rest.isEmpty ? nil : rest].compactMap { $0 }.joined(separator: " ")
        return ImportedIngredient(amount: amount, unit: "", name: name.isEmpty ? cleaned : name)
    }

    /// Macht aus „½“ oder „1½“ Dezimalzahlen („0.5“, „1.5“).
    private func normalizeFractions(_ text: String) -> String {
        let fractions: [Character: String] = ["½": ".5", "¼": ".25", "¾": ".75", "⅓": ".33", "⅔": ".67"]
        var result = ""
        var previousIsDigit = false
        for character in text {
            if let decimal = fractions[character] {
                result += previousIsDigit ? decimal : "0" + decimal
                previousIsDigit = true
            } else {
                result.append(character)
                previousIsDigit = character.isNumber
            }
        }
        return result
    }

    private func string(_ value: Any?) -> String {
        if let value = value as? String {
            return value.htmlDecoded
        }
        if let value = value as? NSNumber {
            return value.stringValue
        }
        return ""
    }

    private func imageString(_ value: Any?) -> String {
        if let value = value as? String {
            return value
        }
        if let values = value as? [String] {
            return values.first ?? ""
        }
        if let dictionary = value as? [String: Any] {
            return string(dictionary["url"])
        }
        return ""
    }

    private func firstInteger(in value: String) -> Int? {
        Int(value.split(whereSeparator: { !$0.isNumber }).first.map(String.init) ?? "")
    }

    private func parseMinutes(_ value: String) -> Int? {
        guard !value.isEmpty else { return nil }
        if value.uppercased().hasPrefix("P") {
            let upper = value.uppercased()
            let pattern = #"^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:\d+S)?)?$"#
            guard let expression = try? NSRegularExpression(pattern: pattern),
                  let match = expression.firstMatch(
                      in: upper,
                      range: NSRange(upper.startIndex ..< upper.endIndex, in: upper)
                  ) else { return nil }
            func part(_ index: Int) -> Int {
                let range = match.range(at: index)
                guard range.location != NSNotFound else { return 0 }
                // Zu große Zahlen werden gekappt, damit nichts überläuft.
                return min(Int((upper as NSString).substring(with: range)) ?? Self.maxPrepMinutes, Self.maxPrepMinutes)
            }
            let minutes = min(part(1) * 1440 + part(2) * 60 + part(3), Self.maxPrepMinutes)
            return minutes > 0 ? minutes : nil
        }
        return firstInteger(in: value)
    }
}

private extension String {
    /// Wandelt gängige HTML-Zeichen („&amp;“, „&#39;“, „&#x27;“) in Text um.
    var htmlDecoded: String {
        var result = self
        let named = [
            "&quot;": "\"", "&apos;": "'", "&lt;": "<", "&gt;": ">", "&nbsp;": " ",
            "&auml;": "ä", "&ouml;": "ö", "&uuml;": "ü", "&Auml;": "Ä", "&Ouml;": "Ö", "&Uuml;": "Ü",
            "&szlig;": "ß", "&ndash;": "–", "&mdash;": "—", "&deg;": "°",
        ]
        for (entity, character) in named {
            result = result.replacingOccurrences(of: entity, with: character)
        }
        let expression = try? NSRegularExpression(pattern: "&#(x[0-9A-Fa-f]+|[0-9]+);")
        let matches = expression?.matches(in: result, range: NSRange(result.startIndex ..< result.endIndex, in: result)) ?? []
        for match in matches.reversed() {
            guard let range = Range(match.range, in: result),
                  let codeRange = Range(match.range(at: 1), in: result) else { continue }
            let code = String(result[codeRange])
            let value = code.hasPrefix("x") || code.hasPrefix("X")
                ? UInt32(code.dropFirst(), radix: 16)
                : UInt32(code)
            if let value, let scalar = Unicode.Scalar(value) {
                result.replaceSubrange(range, with: String(Character(scalar)))
            }
        }
        // „&amp;“ zuletzt, damit „&amp;lt;“ nicht doppelt umgewandelt wird.
        return result.replacingOccurrences(of: "&amp;", with: "&")
    }
}
