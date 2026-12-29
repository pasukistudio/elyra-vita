import SwiftUI

// Die Töne selbst (`VitaTone`) liegen in `VitaPalette.swift`; die Uhr übersetzt
// diese Datei mit.

// MARK: - VitaPersonColor

/// Feste Farben der Personen im Punktekampf: Du immer petrol, die anderen
/// beginnen bei beere. Unabhängig von der Akzentfarbe.
enum VitaPersonColor {
    /// Reihenfolge für die anderen im Haushalt.
    private static let others: [VitaTone] = [.berry, .amber, .indigo, .coral, .blue]

    /// `members` in beliebiger Reihenfolge: Es zählt die Kennung, damit eine
    /// Farbe beim Umbenennen oder bei neuem Punktestand gleich bleibt.
    /// Ehemalige Mitglieder (nil) haben keinen eigenen Ton.
    static func tone(for user: UUID?, me: UUID?, members: [UUID]) -> VitaTone? {
        guard let user else { return nil }
        if user == me { return .petrol }
        let sorted = members.filter { $0 != me }.sorted { $0.uuidString < $1.uuidString }
        guard let index = sorted.firstIndex(of: user) else { return nil }
        return others[index % others.count]
    }
}
