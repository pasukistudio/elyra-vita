import SwiftUI

// MARK: - RecipeMood

/// Farbstimmung eines Rezepts ohne Foto: Grund, Zeichen und Schrift.
enum RecipeMood: CaseIterable {
    case pumpkin, aubergine, banana, salmon, broth, toast, zucchini

    /// Schrift auf dem Grund.
    static let ink = Color(light: 0x2E1A12, dark: 0xFFFFFF)

    var ground: Color { Color(light: groundHex.light, dark: groundHex.dark) }

    /// Der dunkle Grund unabhängig von Hell und Dunkel, für den Kochmodus.
    var deepGround: Color { Color(light: groundHex.dark, dark: groundHex.dark) }

    var symbol: Color {
        switch self {
        case .pumpkin: Color(light: 0xCB5F1E, dark: 0xF2A263)
        case .aubergine: Color(light: 0x7F3A64, dark: 0xDFA5C8)
        case .banana: Color(light: 0xB07A0A, dark: 0xF0CB59)
        case .salmon: Color(light: 0xC44C35, dark: 0xF5A08A)
        case .broth: Color(light: 0x99630F, dark: 0xECC06A)
        case .toast: Color(light: 0x874A22, dark: 0xE0AE88)
        case .zucchini: Color(light: 0x4C7C24, dark: 0xAFD488)
        }
    }

    var groundHex: (light: UInt32, dark: UInt32) {
        switch self {
        case .pumpkin: (0xF6BE86, 0x6E3714)
        case .aubergine: (0xDDBBD2, 0x54283F)
        case .banana: (0xF5D876, 0x5E480C)
        case .salmon: (0xF0BDAC, 0x6A3225)
        case .broth: (0xEBC477, 0x614213)
        case .toast: (0xDFB594, 0x573420)
        case .zucchini: (0xC0DBA0, 0x344F1C)
        }
    }
}

// MARK: - RecipeSymbol

/// Zeichen eines Gerichts. Eine Schüssel gibt es bei den Systemsymbolen nicht,
/// sie ist gezeichnet (`RecipeBowl`).
enum RecipeSymbol: Hashable {
    case system(String)
    case bowl(steam: Bool)
}

// MARK: - RecipeAppearance

/// Farbe und Zeichen eines Rezepts ohne Foto, am Namen erkannt. Nichts davon
/// wird gespeichert; ohne Treffer kommt die Farbe aus der Rezept-ID, damit
/// dasselbe Rezept immer gleich aussieht.
struct RecipeAppearance: Equatable {
    let mood: RecipeMood
    let symbol: RecipeSymbol
    /// Kein Frühstück, Kuchen oder Getränk: taugt als Idee für den Abend.
    let suitsEvening: Bool

    private struct Dish {
        let words: [String]
        let symbol: RecipeSymbol
        let mood: RecipeMood
        var suitsEvening = true
    }

    /// Der erste Treffer gilt, deshalb steht Genaueres oben.
    private static let dishes: [Dish] = [
        Dish(words: ["pfannkuchen", "eierkuchen", "waffel", "crêpe"], symbol: .system("frying.pan.fill"), mood: .banana,
             suitsEvening: false),
        Dish(words: ["flammkuchen", "zwiebelkuchen", "pizza", "quiche"], symbol: .system("fork.knife"), mood: .toast),
        Dish(words: ["tortellini"], symbol: .system("fork.knife"), mood: .pumpkin),
        Dish(words: ["kuchen", "torte", "muffin", "keks", "plätzchen", "brownie", "tiramisu", "dessert", "nachtisch"],
             symbol: .system("birthday.cake.fill"), mood: .aubergine, suitsEvening: false),
        Dish(words: ["haferbrei", "porridge", "haferflocken", "oats", "müsli", "milchreis", "grießbrei"],
             symbol: .bowl(steam: false), mood: .banana, suitsEvening: false),
        Dish(words: ["smoothie", "kakao", "kaffee", "limonade"], symbol: .system("cup.and.saucer.fill"), mood: .banana,
             suitsEvening: false),
        Dish(words: ["lachs", "fisch", "forelle", "garnele", "scholle"], symbol: .system("fish.fill"), mood: .salmon),
        Dish(words: ["möhre", "karotte", "kürbis"], symbol: .system("carrot.fill"), mood: .pumpkin),
        Dish(words: ["suppe", "eintopf", "brühe", "ramen"], symbol: .bowl(steam: true), mood: .broth),
        Dish(words: ["curry", "chili", "gulasch"], symbol: .bowl(steam: true), mood: .pumpkin),
        Dish(words: ["rührei", "omelett", "spiegelei", "pfanne", "bratkartoffel", "schnitzel"],
             symbol: .system("frying.pan.fill"), mood: .toast),
        Dish(words: ["salat", "gemüse", "spinat", "brokkoli", "zucchini", "kräuter"],
             symbol: .system("leaf.fill"), mood: .zucchini),
        Dish(words: ["bete", "rotkohl", "aubergine"], symbol: .system("fork.knife"), mood: .aubergine),
        Dish(words: ["brot", "toast", "sandwich", "burger"], symbol: .system("fork.knife"), mood: .toast),
    ]

    private static let notForEvening = ["frühstück", "dessert", "nachtisch", "getränk", "backen"]

    init(title: String, category: String = "", id: UUID? = nil) {
        let dish = Self.dish(in: title) ?? Self.dish(in: category)
        mood = dish?.mood ?? id.map { Self.mood(of: $0) } ?? .pumpkin
        symbol = dish?.symbol ?? .system("fork.knife")
        let category = category.lowercased()
        suitsEvening = dish?.suitsEvening ?? true && !Self.notForEvening.contains(where: category.contains)
    }

    init(_ recipe: Recipe) {
        self.init(title: recipe.title, category: recipe.category, id: recipe.id)
    }

    private static func dish(in text: String) -> Dish? {
        let text = text.lowercased()
        return dishes.first { $0.words.contains(where: text.contains) }
    }

    private static func mood(of id: UUID) -> RecipeMood {
        // Eigene Summe über die Bytes, denn `hashValue` ist je Start verschieden.
        let bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        let sum = bytes.enumerated().reduce(0) { $0 + ($1.offset + 1) * Int($1.element) }
        return RecipeMood.allCases[sum % RecipeMood.allCases.count]
    }

    // MARK: Rezeptbücher

    /// Zeichen eines Rezeptbuchs, ebenfalls am Namen erkannt.
    static func bookSymbol(for name: String) -> RecipeSymbol {
        let text = name.lowercased()
        if text.contains("liebling") { return .system("heart.fill") }
        if text.contains("schnell") { return .system("timer") }
        if text.contains("backen") { return .system("birthday.cake.fill") }
        return dish(in: name)?.symbol ?? .system("book.closed.fill")
    }
}

// MARK: - RecipeIdea

/// „Idee für heute Abend“: jeden Tag ein anderes Rezept, auf Wunsch das nächste.
enum RecipeIdea {
    /// Was abends passt und schon Zutaten hat. Nach ID geordnet, damit die Idee
    /// beim Ändern eines Rezepts nicht wechselt.
    static func candidates(from recipes: [Recipe], withIngredients ids: Set<UUID>) -> [Recipe] {
        recipes
            .filter { ids.contains($0.id) && RecipeAppearance($0).suitsEvening }
            .sorted { $0.id.uuidString < $1.id.uuidString }
    }

    /// Stelle in den Vorschlägen; nil, wenn es nichts auszusuchen gibt.
    static func index(count: Int, on day: Date, skipped: Int, calendar: Calendar = .current) -> Int? {
        guard count > 1 else { return nil }
        let number = calendar.dateComponents([.day], from: .distantPast, to: calendar.startOfDay(for: day)).day ?? 0
        return (number + skipped) % count
    }
}
