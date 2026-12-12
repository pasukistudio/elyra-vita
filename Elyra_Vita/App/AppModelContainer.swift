import Foundation
import OSLog
import SwiftData

/// Baut den SwiftData-Container der App. Die App und die Mitteilungsaktionen
/// im Hintergrund öffnen damit denselben Speicher.
enum AppModelContainer {
    private static let logger = Logger(subsystem: "de.pasukistudio.elyra-vita", category: "Database")

    /// Immer die neueste Version aus `AppSchema.swift`. Neue Modelle oder Felder
    /// kommen dort als neue Version hinzu, nie direkt hier.
    static let schema = Schema(versionedSchema: AppSchemaCurrent.self)

    /// Die Daten bleiben nach dem Neustart erhalten und liegen nur auf dem Gerät.
    /// `.none` muss ausdrücklich gesetzt sein, weil SwiftData sonst selbst über
    /// eine iCloud-Spiegelung entscheidet.
    static func make() throws -> ModelContainer {
        try make(storeURL: nil, inMemory: false)
    }

    static func make(storeURL: URL?, inMemory: Bool) throws -> ModelContainer {
        let configuration: ModelConfiguration
        if let storeURL {
            configuration = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)
        } else {
            configuration = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: inMemory,
                cloudKitDatabase: .none
            )
        }
        return try open(configuration)
    }

    /// Öffnet den Speicher über den Migrationsplan. Scheitert das, versucht
    /// SwiftData die leichte Migration selbst abzuleiten (neue Felder mit
    /// Standardwert). Erst wenn auch das scheitert, zeigt die App die
    /// Fehlerseite; der Speicher bleibt dabei unangetastet.
    private static func open(_ configuration: ModelConfiguration) throws -> ModelContainer {
        do {
            return try ModelContainer(
                for: schema,
                migrationPlan: AppMigrationPlan.self,
                configurations: [configuration]
            )
        } catch {
            logger.error(
                "Öffnen mit Migrationsplan fehlgeschlagen, versuche ohne: \(error.localizedDescription, privacy: .public)"
            )
            return try ModelContainer(for: schema, configurations: [configuration])
        }
    }

    /// Wie `make`, liefert aber den Fehler zurück. Die App zeigt dann eine
    /// Fehlerseite, statt abzustürzen.
    static func result(storeURL: URL? = nil, inMemory: Bool = false) -> Result<ModelContainer, Error> {
        Result { try make(storeURL: storeURL, inMemory: inMemory) }
    }

    /// Der eine Container des Prozesses. Die App-Szene und die Mitteilungsaktionen
    /// verwenden ihn gemeinsam, damit ein Abschluss aus der Mitteilung sofort in
    /// der laufenden Oberfläche ankommt und keine zweite Kopie des Speichers entsteht.
    static let sharedResult: Result<ModelContainer, Error> = result(inMemory: usesInMemoryStore)

    /// Startargument der UI-Tests: leerer Speicher im Arbeitsspeicher, damit die
    /// Tests nie in die echten Daten schreiben.
    static let inMemoryLaunchArgument = "--uitest-in-memory"

    static var usesInMemoryStore: Bool {
        ProcessInfo.processInfo.arguments.contains(inMemoryLaunchArgument)
    }

    static func shared() throws -> ModelContainer {
        try sharedResult.get()
    }
}
