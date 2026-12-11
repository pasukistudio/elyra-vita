import Foundation

// MARK: - ProfileInitials

/// Kürzel für den Avatar im Profilkopf: „Pascal Smith“ → „PS“, „Mira“ → „M“.
enum ProfileInitials {
    static func make(from name: String) -> String? {
        let words = name
            .split(whereSeparator: { $0.isWhitespace || $0 == "-" })
            .filter { $0.first?.isLetter == true }
        guard let first = words.first?.first else { return nil }
        guard words.count > 1, let last = words.last?.first else {
            return String(first).uppercased()
        }
        return (String(first) + String(last)).uppercased()
    }
}
