import Foundation

// MARK: - BLSRecord

/// Eine Zeile der gebündelten BLS-Datei.
nonisolated struct BLSRecord: Sendable {
    let code: String
    let name: String
    let isLiquid: Bool
    /// kcal, Eiweiß, Kohlenhydrate, Fett, Zucker, Ballaststoffe, gesättigte
    /// Fettsäuren, Salz je 100 g; `nil`, wenn der BLS keinen Wert angibt.
    let values: [Double?]
}

// MARK: - BLSIndex

/// Die eingelesene BLS-Datei mit vorberechneten Suchschlüsseln.
///
/// Jedes Wort wird nur einmal gespeichert. Eine Suche bewertet so zuerst die
/// Wörter und erst danach die Lebensmittel, statt für jede Zeile neu zu rechnen.
nonisolated struct BLSIndex: Sendable {
    /// Eine Schreibweise eines Namens.
    private struct Key: Sendable {
        let words: [Int]
        /// Alle Wörter ohne Zwischenraum, als UTF-8 für den schnellen Vergleich.
        let joined: [UInt8]
    }

    let records: [BLSRecord]
    private let keys: [[Key]]
    private let vocabulary: [String]
    private let preferred: Set<Int>
    private let indexByCode: [String: Int]
    private let indexByName: [String: Int]

    /// Ab so vielen Treffern ohne Tippfehler entfällt die teure zweite Runde.
    private static let enoughMatches = 5

    // MARK: Einlesen

    /// - Parameters:
    ///   - data: Inhalt der erzeugten `BLSCatalog.json`.
    ///   - aliases: Zusätzliche Suchnamen je BLS-Code. Diese Einträge stehen
    ///     bei gleicher Güte vorn.
    init(data: Data, aliases: [String: [String]] = [:]) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = root["lebensmittel"] as? [[Any]]
        else { throw CocoaError(.fileReadCorruptFile) }

        var records: [BLSRecord] = []
        var keys: [[Key]] = []
        var vocabulary: [String] = []
        var wordIDs: [String: Int] = [:]
        var preferred = Set<Int>()
        var indexByCode: [String: Int] = [:]
        var indexByName: [String: Int] = [:]
        records.reserveCapacity(rows.count)
        keys.reserveCapacity(rows.count)

        for row in rows {
            guard row.count == 11,
                  let code = row[0] as? String,
                  let name = row[1] as? String,
                  let liquid = row[2] as? NSNumber
            else { throw CocoaError(.fileReadCorruptFile) }

            let index = records.count
            records.append(BLSRecord(
                code: code,
                name: name,
                isLiquid: liquid.boolValue,
                values: row[3...].map { ($0 as? NSNumber)?.doubleValue }
            ))
            indexByCode[code] = index

            var names = [name] + Self.synonyms(for: name)
            if let extra = aliases[code] {
                names += extra
                preferred.insert(index)
            }
            var entryKeys: [Key] = []
            for (position, text) in names.enumerated() {
                for words in FoodSearch.variants(of: text) {
                    let ids = words.map { word in
                        if let id = wordIDs[word] { return id }
                        wordIDs[word] = vocabulary.count
                        vocabulary.append(word)
                        return vocabulary.count - 1
                    }
                    entryKeys.append(Key(words: ids, joined: Array(words.joined().utf8)))
                    if position == 0 {
                        indexByName[words.joined(separator: " ")] = index
                    }
                }
            }
            keys.append(entryKeys)
        }

        self.records = records
        self.keys = keys
        self.vocabulary = vocabulary
        self.preferred = preferred
        self.indexByCode = indexByCode
        self.indexByName = indexByName
    }

    /// Der BLS schreibt „Hühnerei“ und „Teigwaren“, gesucht wird nach „Ei“ und „Nudeln“.
    private static func synonyms(for name: String) -> [String] {
        let replaced = name
            .replacingOccurrences(of: "Hühnerei", with: "Ei")
            .replacingOccurrences(of: "Eierteigwaren", with: "Eiernudeln Nudeln")
            .replacingOccurrences(of: "teigwaren", with: "nudeln")
            .replacingOccurrences(of: "Teigwaren", with: "Nudeln")
        return replaced == name ? [] : [replaced]
    }

    // MARK: Abfragen

    func record(code: String) -> BLSRecord? {
        indexByCode[code].map { records[$0] }
    }

    /// Das Lebensmittel, dessen Name Wort für Wort der Eingabe entspricht.
    func record(named name: String) -> BLSRecord? {
        FoodSearch.variants(of: name)
            .lazy
            .compactMap { indexByName[$0.joined(separator: " ")] }
            .first
            .map { records[$0] }
    }

    /// Passende Lebensmittel, beste zuerst. Bei gleicher Güte stehen die
    /// häufigen und dann die kurzen Namen vorn.
    func search(_ query: String, limit: Int) -> [BLSRecord] {
        let queries = FoodSearch.variants(of: query)
        guard !queries.isEmpty else { return [] }

        var matches = matches(for: queries, typos: false)
        if matches.count < Self.enoughMatches {
            matches = self.matches(for: queries, typos: true)
        }
        return matches
            .map { match in
                (
                    score: match.score,
                    rank: preferred.contains(match.index) ? 0 : 1,
                    length: records[match.index].name.count,
                    index: match.index
                )
            }
            .sorted { ($1.score, $0.rank, $0.length, $0.index) < ($0.score, $1.rank, $1.length, $1.index) }
            .prefix(limit)
            .map { records[$0.index] }
    }

    private func matches(for queries: [[String]], typos: Bool) -> [(index: Int, score: Int)] {
        let prepared = queries.map { words in
            (
                joined: Array(words.joined().utf8),
                scores: words.map { word in
                    vocabulary.map { FoodSearch.score(word: word, candidate: $0, typos: typos) ?? -1 }
                }
            )
        }

        var result: [(index: Int, score: Int)] = []
        for (index, entryKeys) in keys.enumerated() {
            var best = -1
            for query in prepared {
                for key in entryKeys {
                    best = max(best, Self.score(key, joined: query.joined, scores: query.scores))
                }
            }
            if best >= 0 {
                result.append((index, best))
            }
        }
        return result
    }

    /// Wie `FoodSearch.score`, aber mit bereits bewerteten Wörtern; -1 ohne Treffer.
    private static func score(_ key: Key, joined query: [UInt8], scores: [[Int]]) -> Int {
        var total = 0
        for wordScores in scores {
            var best = -1
            for word in key.words {
                best = max(best, wordScores[word])
            }
            guard best >= 0 else {
                // Getrennt und zusammen geschrieben („Haferflocken“).
                guard query.count >= FoodSearch.minimumPartLength, contains(key.joined, query) else { return -1 }
                total = FoodSearch.joinedScore * scores.count
                break
            }
            total += best
        }
        let isPrefix = key.joined.starts(with: query)
        return total / scores.count
            + FoodSearch.nameBonus(isExact: isPrefix && key.joined.count == query.count, isPrefix: isPrefix)
    }

    private static func contains(_ text: [UInt8], _ part: [UInt8]) -> Bool {
        guard let first = part.first, text.count >= part.count else { return false }
        for start in 0 ... (text.count - part.count) where text[start] == first {
            if text[start ..< start + part.count].elementsEqual(part) { return true }
        }
        return false
    }
}
