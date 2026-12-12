import SwiftData
@testable import Elyra_Vita

/// Leerer Speicher im Arbeitsspeicher mit dem echten Schema und Migrationsplan der App.
@MainActor
enum TestStore {
    static func inMemory() throws -> ModelContainer {
        try AppModelContainer.make(storeURL: nil, inMemory: true)
    }
}
