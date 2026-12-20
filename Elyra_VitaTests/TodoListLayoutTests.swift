import XCTest
@testable import Elyra_Vita

/// Eigene Reihenfolge und eingeklappte Aufgabenlisten (nur auf dem Gerät).
final class TodoListLayoutTests: XCTestCase {
    private let a = UUID()
    private let b = UUID()
    private let c = UUID()
    private let d = UUID()

    // MARK: - Reihenfolge

    func testWithoutStoredOrderKeepsGivenOrder() {
        XCTAssertEqual(TodoListLayout.ordered([a, b, c], order: [], id: { $0 }), [a, b, c])
    }

    func testStoredOrderWins() {
        XCTAssertEqual(TodoListLayout.ordered([a, b, c], order: [c, a, b], id: { $0 }), [c, a, b])
    }

    func testNewListsComeFirstInGivenOrder() {
        // d und b fehlen in der gemerkten Reihenfolge (neu oder geteilt).
        XCTAssertEqual(TodoListLayout.ordered([d, a, b, c], order: [c, a], id: { $0 }), [d, b, c, a])
    }

    func testDeletedListsInStoredOrderAreIgnored() {
        XCTAssertEqual(TodoListLayout.ordered([a, c], order: [c, b, a], id: { $0 }), [c, a])
    }

    func testDuplicateIDsInStoredOrderDoNotCrash() {
        XCTAssertEqual(TodoListLayout.ordered([a, b], order: [b, a, b], id: { $0 }), [b, a])
    }

    func testDragMovesLikeOnMove() {
        // Wie `Array.move(fromOffsets:toOffset:)`.
        XCTAssertEqual(TodoListLayout.moving([a, b, c, d], from: [0], to: 3), [b, c, a, d])
        XCTAssertEqual(TodoListLayout.moving([a, b, c, d], from: [3], to: 0), [d, a, b, c])
        XCTAssertEqual(TodoListLayout.moving([a, b, c, d], from: [1], to: 4), [a, c, d, b])
        XCTAssertEqual(TodoListLayout.moving([a, b, c, d], from: [0, 2], to: 4), [b, d, a, c])
        XCTAssertEqual(TodoListLayout.moving([a, b, c, d], from: [2], to: 2), [a, b, c, d])
    }

    func testMoveByOneStopsAtEdges() {
        XCTAssertEqual(TodoListLayout.moving([a, b, c], id: b, by: -1), [b, a, c])
        XCTAssertEqual(TodoListLayout.moving([a, b, c], id: b, by: 1), [a, c, b])
        XCTAssertEqual(TodoListLayout.moving([a, b, c], id: a, by: -1), [a, b, c])
        XCTAssertEqual(TodoListLayout.moving([a, b, c], id: c, by: 1), [a, b, c])
        XCTAssertEqual(TodoListLayout.moving([a, b, c], id: d, by: 1), [a, b, c])
    }

    // MARK: - Eingeklappt

    func testToggleCollapse() {
        let once = TodoListLayout.toggling(a, in: [], existing: [a, b])
        XCTAssertEqual(once, [a])
        XCTAssertEqual(TodoListLayout.toggling(a, in: once, existing: [a, b]), [])
    }

    func testToggleDropsDeletedLists() {
        // c gibt es nicht mehr: fällt beim nächsten Umklappen weg.
        XCTAssertEqual(TodoListLayout.toggling(b, in: [a, c], existing: [a, b]), [a, b])
    }

    // MARK: - Speichern

    func testEncodeDecodeRoundTrip() {
        let raw = TodoListLayout.encode([a, b, c])
        XCTAssertEqual(TodoListLayout.decode(raw), [a, b, c])
        XCTAssertEqual(TodoListLayout.decode(""), [])
        XCTAssertEqual(TodoListLayout.decode("kaputt,\(a.uuidString)"), [a])
    }

    func testStoredOrderReadsDefaults() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "TodoListLayoutTests-\(UUID().uuidString)"))
        XCTAssertEqual(TodoListLayout.storedOrder(in: defaults), [])
        defaults.set(TodoListLayout.encode([b, a]), forKey: TodoListLayout.orderKey)
        XCTAssertEqual(TodoListLayout.storedOrder(in: defaults), [b, a])
    }
}
