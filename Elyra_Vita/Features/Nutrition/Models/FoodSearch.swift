import Foundation

// MARK: - FoodSearch

/// Tolerante Suche über Lebensmittelnamen und Marken.
///
/// Gefunden werden Wortanfänge („haferflock“), Wortteile („flocken“),
/// Umschreibungen von Umlauten („Muesli“ und „Müsli“), einfache Plurale und
/// kleine Tippfehler. Jedes eingegebene Wort muss passen.
nonisolated enum FoodSearch {
    // MARK: - Bewertung

    private enum Score {
        static let exactWord = 100
        static let wordPrefix = 80
        static let wordPart = 60
        static let joinedPart = 55
        static let plural = 45
        static let typo = 40
        static let typoWithinWord = 30
        static let typoPenalty = 5
        static let brandPenalty = 10
        static let exactName = 50
        static let namePrefix = 20
    }

    /// Ab dieser Länge zählt ein Treffer mitten im Wort („ei“ findet nicht „Reis“).
    static let minimumPartLength = 3

    // MARK: - Öffentliche Abfragen

    /// Güte des Treffers; `nil`, wenn das Lebensmittel nicht passt.
    static func score(query: String, name: String, brand: String = "") -> Int? {
        let queries = variants(of: query)
        guard !queries.isEmpty else { return nil }
        let names = variants(of: name)
        let brands = variants(of: brand)

        var best: Int?
        for queryWords in queries {
            for nameWords in names.isEmpty ? [[]] : names {
                for brandWords in brands.isEmpty ? [[]] : brands {
                    guard let value = score(queryWords, name: nameWords, brand: brandWords) else { continue }
                    best = max(best ?? value, value)
                }
            }
        }
        return best
    }

    /// Passende Elemente, beste zuerst. Bei gleicher Güte bleibt die
    /// ursprüngliche Reihenfolge erhalten. Ohne Suchbegriff bleibt alles stehen.
    static func ranked(_ foods: [NutritionFood], query: String) -> [NutritionFood] {
        ranked(foods, query: query, name: \.name, brand: \.brand)
    }

    static func ranked<Element>(
        _ elements: [Element],
        query: String,
        name: (Element) -> String,
        brand: (Element) -> String
    ) -> [Element] {
        guard !variants(of: query).isEmpty else { return elements }
        return elements.enumerated()
            .compactMap { index, element -> (score: Int, index: Int, element: Element)? in
                score(query: query, name: name(element), brand: brand(element))
                    .map { ($0, index, element) }
            }
            .sorted { $0.score == $1.score ? $0.index < $1.index : $0.score > $1.score }
            .map(\.element)
    }

    // MARK: - Normalisierung

    /// Die Wörter eines Textes in bis zu zwei Schreibweisen: Umlaute ohne
    /// Punkte („musli“) und ausgeschrieben („muesli“). ß wird immer zu „ss“.
    static func variants(of text: String) -> [[String]] {
        let lowercased = text.precomposedStringWithCanonicalMapping
            .lowercased()
            .replacingOccurrences(of: "ß", with: "ss")
        let transcribed = lowercased
            .replacingOccurrences(of: "ä", with: "ae")
            .replacingOccurrences(of: "ö", with: "oe")
            .replacingOccurrences(of: "ü", with: "ue")

        var result: [[String]] = []
        for candidate in [lowercased, transcribed] {
            let words = candidate
                .folding(options: .diacriticInsensitive, locale: Locale(identifier: "de_DE"))
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                .map(String.init)
            if !words.isEmpty, !result.contains(words) {
                result.append(words)
            }
        }
        return result
    }

    // MARK: - Vergleich

    private static func score(_ query: [String], name: [String], brand: [String]) -> Int? {
        let joinedQuery = query.joined()
        let joinedName = name.joined()
        var total = 0

        for word in query {
            let inName = name.compactMap { score(word: word, candidate: $0) }.max()
            let inBrand = brand.compactMap { score(word: word, candidate: $0) }.max()
                .map { $0 - Score.brandPenalty }
            guard let best = [inName, inBrand].compactMap({ $0 }).max() else {
                // Getrennt und zusammen geschrieben („Hafer Flocken“).
                guard joinedQuery.count >= minimumPartLength, joinedName.contains(joinedQuery) else { return nil }
                return joinedScore + nameBonus(isExact: joinedName == joinedQuery,
                                               isPrefix: joinedName.hasPrefix(joinedQuery))
            }
            total += best
        }

        return total / query.count + nameBonus(isExact: joinedName == joinedQuery,
                                               isPrefix: joinedName.hasPrefix(joinedQuery))
    }

    // MARK: - Bausteine für vorberechnete Suchschlüssel

    /// Güte, wenn die Eingabe nur ohne Wortgrenzen im Namen steht.
    static let joinedScore = Score.joinedPart

    /// Zuschlag, wenn der ganze Name der Eingabe entspricht oder mit ihr beginnt.
    static func nameBonus(isExact: Bool, isPrefix: Bool) -> Int {
        if isExact { return Score.exactName }
        return isPrefix ? Score.namePrefix : 0
    }

    /// Güte eines eingegebenen Worts gegen ein Wort des Namens. Ohne
    /// `typos` entfällt die teure Tippfehler-Prüfung.
    static func score(word: String, candidate: String, typos: Bool = true) -> Int? {
        if word == candidate { return Score.exactWord }
        if candidate.hasPrefix(word) { return Score.wordPrefix }
        if word.count >= minimumPartLength, candidate.contains(word) { return Score.wordPart }
        if ["e", "n", "en", "er"].contains(where: { word == candidate + $0 }) { return Score.plural }
        return typos ? typoScore(word: word, candidate: candidate) : nil
    }

    /// Erlaubt ab 4 Zeichen einen und ab 8 Zeichen zwei Tippfehler.
    private static func typoScore(word: String, candidate: String) -> Int? {
        let allowed = word.count < 4 ? 0 : (word.count < 8 ? 1 : 2)
        guard allowed > 0 else { return nil }
        // Kurze Wörter ähneln sich zu leicht; der Anfang muss stimmen.
        if word.count == 4, word.first != candidate.first { return nil }

        if abs(word.count - candidate.count) <= allowed {
            let distance = distance(word, candidate, anywhere: false)
            if distance <= allowed { return Score.typo - distance * Score.typoPenalty }
        }
        // Vertippt mitten in einem zusammengesetzten Wort („jogurt“ in „naturjoghurt“).
        guard word.count >= 6, candidate.count > word.count else { return nil }
        let distance = distance(word, candidate, anywhere: true)
        return distance <= allowed ? Score.typoWithinWord - distance * Score.typoPenalty : nil
    }

    /// Editierabstand, vertauschte Nachbarzeichen zählen als ein Fehler. Mit
    /// `anywhere` gilt der Abstand zum ähnlichsten Ausschnitt von `text`.
    private static func distance(_ pattern: String, _ text: String, anywhere: Bool) -> Int {
        let pattern = Array(pattern)
        let text = Array(text)
        guard !pattern.isEmpty, !text.isEmpty else { return max(pattern.count, text.count) }

        var beforePrevious: [Int] = []
        var previous = anywhere ? Array(repeating: 0, count: text.count + 1) : Array(0 ... text.count)
        for row in 1 ... pattern.count {
            var current = [row] + Array(repeating: 0, count: text.count)
            for column in 1 ... text.count {
                let cost = pattern[row - 1] == text[column - 1] ? 0 : 1
                current[column] = min(previous[column] + 1, current[column - 1] + 1, previous[column - 1] + cost)
                if row > 1, column > 1,
                   pattern[row - 1] == text[column - 2], pattern[row - 2] == text[column - 1] {
                    current[column] = min(current[column], beforePrevious[column - 2] + 1)
                }
            }
            beforePrevious = previous
            previous = current
        }
        return anywhere ? previous.min() ?? pattern.count : previous[text.count]
    }
}
