import Foundation
import SwiftUI

// MARK: - TodayCard

/// Eine Karte der Heute-Seite. Der Tagesstreifen gehört nicht dazu und bleibt immer oben.
enum TodayCard: String, CaseIterable, Identifiable {
    case calories
    case water
    case habits
    case weight
    case tasks
    case health

    var id: String { rawValue }

    var title: String {
        switch self {
        case .calories: "Kalorien und Makros"
        case .water: "Wasser"
        case .habits: "Gewohnheiten"
        case .weight: "Gewicht"
        case .tasks: "Aufgaben heute"
        case .health: "Tageswerte aus Apple Health"
        }
    }

    var systemImage: String {
        switch self {
        case .calories: "flame.fill"
        case .water: "drop.fill"
        case .habits: "checkmark.seal.fill"
        case .weight: "scalemass.fill"
        case .tasks: "list.bullet"
        case .health: "heart.fill"
        }
    }

    var color: Color {
        switch self {
        case .calories: VitaPalette.calories
        case .water: VitaPalette.water
        case .habits: VitaPalette.habits
        case .weight: VitaPalette.weight
        case .tasks: VitaPalette.tasks
        case .health: VitaPalette.health
        }
    }
}

// MARK: - TodayCardLayout

/// Reihenfolge und Sichtbarkeit der Heute-Karten. Wird als JSON in den
/// UserDefaults gespeichert (kein SwiftData, kein Sync).
///
/// Gespeichert werden Rohwerte als Text. Unbekannte Karten (z. B. nach einem
/// Rückschritt auf eine ältere Version) werden beim Laden verworfen, neue
/// Karten aus einem Update an ihrer Standardstelle eingefügt.
struct TodayCardLayout: Equatable {
    static let storageKey = "today.cardLayout"

    /// Alle Karten in der gewählten Reihenfolge, jede genau einmal.
    private(set) var order: [TodayCard]
    /// Ausgeblendete Karten.
    private(set) var hidden: Set<TodayCard>

    static let standard = TodayCardLayout(order: TodayCard.allCases, hidden: [])

    init(order: [TodayCard], hidden: Set<TodayCard>) {
        self.order = Self.completed(order)
        self.hidden = hidden
    }

    /// Sichtbare Karten in der gewählten Reihenfolge.
    var visibleCards: [TodayCard] {
        order.filter { !hidden.contains($0) }
    }

    var isStandard: Bool { self == .standard }

    func isVisible(_ card: TodayCard) -> Bool {
        !hidden.contains(card)
    }

    mutating func setVisible(_ visible: Bool, for card: TodayCard) {
        if visible {
            hidden.remove(card)
        } else {
            hidden.insert(card)
        }
    }

    mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        order.move(fromOffsets: source, toOffset: destination)
    }

    mutating func reset() {
        self = .standard
    }

    // MARK: Ergänzen

    /// Entfernt doppelte Karten und fügt fehlende an ihrer Standardstelle ein:
    /// direkt hinter der Karte, die im Standard davor steht.
    private static func completed(_ cards: [TodayCard]) -> [TodayCard] {
        var result: [TodayCard] = []
        for card in cards where !result.contains(card) {
            result.append(card)
        }
        let standardOrder = TodayCard.allCases
        for (index, card) in standardOrder.enumerated() where !result.contains(card) {
            let predecessors = standardOrder[..<index].reversed()
            if let anchor = predecessors.first(where: result.contains),
               let anchorIndex = result.firstIndex(of: anchor) {
                result.insert(card, at: anchorIndex + 1)
            } else {
                result.insert(card, at: 0)
            }
        }
        return result
    }

    // MARK: Speichern

    private struct Stored: Codable {
        var order: [String]
        var hidden: [String]
    }

    /// Liest gespeicherte Daten; leere oder kaputte Daten ergeben den Standard.
    init(data: Data) {
        guard !data.isEmpty, let stored = try? JSONDecoder().decode(Stored.self, from: data) else {
            self = .standard
            return
        }
        self.init(
            order: stored.order.compactMap(TodayCard.init(rawValue:)),
            hidden: Set(stored.hidden.compactMap(TodayCard.init(rawValue:)))
        )
    }

    var data: Data {
        let stored = Stored(
            order: order.map(\.rawValue),
            hidden: order.filter(hidden.contains).map(\.rawValue)
        )
        return (try? JSONEncoder().encode(stored)) ?? Data()
    }
}
