import Foundation

/// Seiten im Tab „Rezepte“. `from` hält den Zoom-Übergang eindeutig, wenn
/// dasselbe Rezept als Idee, in der Übersicht und in einem Buch steht.
enum RecipeRoute: Hashable {
    enum Origin: Hashable {
        case idea
        case list(RecipeCollection)
    }

    case recipe(UUID, from: Origin)
    case collection(RecipeCollection)
}
