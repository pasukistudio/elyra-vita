import Foundation

// MARK: - ShoppingCategory

/// Abteilungen im Supermarkt, in der Reihenfolge eines üblichen Rundgangs.
enum ShoppingCategory: String, CaseIterable, Identifiable {
    case produce
    case bakery
    case dairy
    case meat
    case frozen
    case pantry
    case drinks
    case sweets
    case household
    case other

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .produce: "Obst & Gemüse"
        case .bakery: "Brot & Backwaren"
        case .dairy: "Kühlregal"
        case .meat: "Fleisch & Fisch"
        case .frozen: "Tiefkühl"
        case .pantry: "Vorrat"
        case .drinks: "Getränke"
        case .sweets: "Süßes & Snacks"
        case .household: "Haushalt & Drogerie"
        case .other: "Sonstiges"
        }
    }

    var icon: String {
        switch self {
        case .produce: "leaf.fill"
        case .bakery: "birthday.cake.fill"
        case .dairy: "thermometer.snowflake"
        case .meat: "fork.knife"
        case .frozen: "snowflake"
        case .pantry: "shippingbox.fill"
        case .drinks: "cup.and.saucer.fill"
        case .sweets: "gift.fill"
        case .household: "house.fill"
        case .other: "cart.fill"
        }
    }
}

// MARK: - Erkennung

extension ShoppingCategory {
    /// Ordnet einen Artikelnamen einer Abteilung zu. Maßgeblich ist das letzte
    /// Wort eines zusammengesetzten Worts („Hafermilch“ ist Milch, „Wassermelone“
    /// ist Melone); fehlt ein Treffer, bleibt der Artikel in „Sonstiges“.
    static func detect(_ name: String) -> ShoppingCategory {
        let words = ShoppingText.words(name)
        var best: (category: ShoppingCategory, score: Int)?

        for word in words {
            for (category, keywords) in keywordTable {
                for keyword in keywords {
                    guard let score = matchScore(word: word, keyword: keyword) else { continue }
                    if best == nil || score > best!.score {
                        best = (category, score)
                    }
                }
            }
        }
        return best?.category ?? .other
    }

    /// Gleiches Wort zählt am meisten, dann ein Wortende (Kernwort), dann ein
    /// langer Bestandteil. Kurze Stichwörter gelten nur als ganzes Wort.
    private static func matchScore(word: String, keyword: String) -> Int? {
        if word == keyword {
            return 40 + keyword.count
        }
        let pluralEndings = keyword.count <= 3 ? ["er", "en"] : ["n", "en", "e", "er"]
        if pluralEndings.contains(where: { word == keyword + $0 }) {
            return 38 + keyword.count
        }
        if keyword.count >= 4, word.hasSuffix(keyword) {
            return 20 + keyword.count
        }
        if keyword.count >= 6, word.contains(keyword) {
            return keyword.count
        }
        return nil
    }

    // Stichwörter ohne Umlaute, kleingeschrieben („käse“ → „kase“).
    private static let keywordTable: [ShoppingCategory: [String]] = [
        .produce: [
            "apfel", "birne", "banane", "orange", "zitrone", "limette", "mandarine", "clementine", "traube",
            "erdbeere", "himbeere", "heidelbeere", "blaubeere", "brombeere", "kirsche", "pflaume", "pfirsich",
            "nektarine", "melone", "ananas", "mango", "kiwi", "avocado", "granatapfel", "tomate", "gurke",
            "paprika", "zwiebel", "knoblauch", "kartoffel", "karotte", "mohre", "salat", "spinat", "brokkoli",
            "blumenkohl", "kohl", "zucchini", "aubergine", "lauch", "porree", "sellerie", "radieschen",
            "rettich", "pilz", "champignon", "ingwer", "kurbis", "susskartoffel", "petersilie", "schnittlauch",
            "basilikum", "dill", "minze", "koriander", "rosmarin", "thymian", "rucola", "mangold", "fenchel",
            "spargel", "rhabarber", "obst", "gemuse", "beeren", "bete", "kohlrabi", "chicoree", "ruebe",
            "frühlingszwiebel", "fruhlingszwiebel", "lauchzwiebel", "peperoni", "chili", "mais",
        ],
        .bakery: [
            "brot", "brotchen", "semmel", "toast", "brezel", "croissant", "kuchen", "baguette", "zopf",
            "fladenbrot", "laugenbrezel", "bagel", "torte", "geback", "toastbrot", "vollkornbrot", "wrap",
        ],
        .dairy: [
            "milch", "joghurt", "jogurt", "quark", "kase", "butter", "margarine", "sahne", "schmand",
            "fraiche", "frischkase", "mozzarella", "parmesan", "gouda", "feta", "halloumi", "ei", "skyr",
            "buttermilch", "kefir", "mascarpone", "ricotta", "hafermilch", "sojamilch", "mandelmilch",
            "pudding", "dessert", "aufstrich", "hummus", "tofu",
        ],
        .meat: [
            "fleisch", "hahnchen", "huhn", "pute", "rind", "schwein", "hack", "hackfleisch", "wurst",
            "schinken", "salami", "speck", "bratwurst", "lachs", "fisch", "garnele", "forelle", "schnitzel",
            "steak", "filet", "kotelett", "gulasch", "leberwurst", "aufschnitt", "brust", "wurstchen",
            "bockwurst", "leberkase", "lamm", "ente",
        ],
        .frozen: [
            "tiefkuhl", "tk", "pizza", "pommes", "eiscreme", "eis", "fischstabchen", "nuggets", "rahmspinat",
            "tiefkuhlpizza", "tiefkuhlgemuse", "eiswurfel", "gefrorene",
        ],
        .pantry: [
            "nudel", "nudeln", "spaghetti", "penne", "pasta", "reis", "mehl", "zucker", "salz", "pfeffer",
            "gewurz", "olivenol", "rapsol", "sonnenblumenol", "kokosol", "speiseol", "sesamol", "ol", "essig",
            "senf", "ketchup", "mayonnaise", "majo", "sauce", "sosse", "passata", "tomatenmark", "konserve",
            "dose", "linsen", "bohnen", "kichererbsen", "haferflocken", "musli", "cornflakes", "cerealien",
            "honig", "marmelade", "konfituere", "nussnougatcreme", "nusse", "mandeln", "backpulver", "hefe",
            "vanille", "speisestarke", "couscous", "bulgur", "quinoa", "griess", "suppe", "bruhe", "fond",
            "sauerkraut", "oliven", "kapern", "thunfisch", "kokosmilch", "tomatensauce", "erdnussbutter",
            "ahornsirup", "sirup", "gemusebruhe", "paniermehl", "maisstarke", "rosinen", "trockenobst",
            "haferdrink", "pesto", "gnocchi", "wurzmittel", "zimt", "paprikapulver", "curry",
        ],
        .drinks: [
            "wasser", "mineralwasser", "saft", "limonade", "cola", "fanta", "sprite", "bier", "wein", "sekt",
            "tee", "kaffee", "kakao", "drink", "getrank", "schorle", "energy", "smoothie", "limo",
            "whisky", "prosecco", "gin", "vodka", "rum", "likor", "espresso", "eistee",
        ],
        .sweets: [
            "schokolade", "schoko", "bonbon", "gummibar", "gummibaren", "chips", "keks", "kekse", "riegel",
            "popcorn", "cracker", "salzstange", "salzstangen", "praline", "lakritz", "waffel", "snack",
            "fruchtgummi", "lolli", "marzipan", "nussmischung", "erdnusse", "salznusse",
        ],
        .household: [
            "spulmittel", "waschmittel", "shampoo", "duschgel", "seife", "zahnpasta", "zahnburste",
            "toilettenpapier", "klopapier", "kuchenrolle", "taschentucher", "tabs", "mullbeutel",
            "mullsack", "schwamm", "deo", "handcreme", "sonnencreme", "windeln", "batterie", "batterien",
            "gluhbirne", "kerze", "alufolie", "backpapier", "frischhaltefolie", "gefrierbeutel", "putzmittel",
            "reiniger", "rasierer", "tampons", "pflaster", "weichspuler", "spulmaschinentabs", "zahnseide",
            "duschbad", "badreiniger", "geschirrtuch", "lappen",
        ],
    ]
}

// MARK: - Zuordnung zu einem Artikel

extension ShoppingListItem {
    /// Die Abteilung dieses Artikels: eigene Wahl, sonst die früher für diesen
    /// Namen gewählte, sonst die Erkennung.
    func category(history: [ShoppingListItemHistory]) -> ShoppingCategory {
        if let chosen = ShoppingCategory(rawValue: categoryRawValue) {
            return chosen
        }
        let key = ShoppingText.key(name)
        if let remembered = history.first(where: { $0.listID == listID && ShoppingText.key($0.name) == key }),
           let chosen = ShoppingCategory(rawValue: remembered.categoryRawValue) {
            return chosen
        }
        return .detect(name)
    }
}

// MARK: - ShoppingText

enum ShoppingText {
    /// Schlüssel zum Vergleichen von Namen: klein, ohne Umlaute und Leerraum.
    static func key(_ name: String) -> String {
        words(name).joined(separator: " ")
    }

    static func words(_ name: String) -> [String] {
        name.lowercased()
            .replacingOccurrences(of: "ß", with: "ss")
            .folding(options: .diacriticInsensitive, locale: nil)
            .split(whereSeparator: { !$0.isLetter })
            .map(String.init)
    }
}
