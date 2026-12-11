import Foundation

/// Frei wählbare Wassermengen (Favoriten). Sie werden auf dem iPhone verwaltet
/// und der Uhr als Schnellwahl mitgeschickt.
nonisolated enum WaterFavorites {
    static let defaults = [150, 250, 330, 500]
    static let maxCount = 6
    static let range = WatchWaterRequest.allowedRange
    static let step = WatchWaterRequest.validStep

    private static let key = "water.favorites"

    static func load(from store: UserDefaults = .standard) -> [Int] {
        guard let stored = store.array(forKey: key) as? [Int] else { return defaults }
        return normalized(stored)
    }

    static func save(_ values: [Int], to store: UserDefaults = .standard) {
        store.set(normalized(values), forKey: key)
    }

    /// Nur gültige, einmalige Mengen, aufsteigend, höchstens `maxCount`.
    static func normalized(_ values: [Int]) -> [Int] {
        let valid = Set(values.filter { range.contains($0) && $0 % step == 0 })
        return Array(valid.sorted().prefix(maxCount))
    }
}
