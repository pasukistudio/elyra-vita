#if DEBUG
import CryptoKit
import XCTest
@testable import Elyra_Vita

/// Vorarbeit für den Abgleich der Rezepte (#26): JSON-Spalten, Eltern je
/// Tabelle und eigener Zählerstand je Tabellengruppe.
final class SyncJSONTests: XCTestCase {
    private let ingredients: SyncValue = .array([
        .object(["name": .string("Mehl"), "amount": .string("200"), "unit": .string("g")]),
        .object(["name": .string("Äpfel „frisch“"), "amount": .string("1,5"), "unit": .string("kg")]),
    ])

    func testJSONSurvivesTheRoundTrip() throws {
        let row: SyncRow = [
            "id": .string("a"),
            "ingredients": ingredients,
            "steps": .array([.object(["instruction": .string("Rühren"), "duration_seconds": .int(60)])]),
            "empty": .array([]),
            "nested": .object(["list": .array([.int(1), .null, .bool(true)])]),
        ]
        let data = try JSONEncoder().encode(row)
        let decoded = try JSONDecoder().decode(SyncRow.self, from: data)
        XCTAssertEqual(decoded, row)
        XCTAssertEqual(SyncFingerprint.of(decoded), SyncFingerprint.of(row))
    }

    func testFingerprintDoesNotDependOnKeyOrder() throws {
        // Wie Postgres (jsonb) die Schlüssel zurückschickt, ist offen.
        let fromServer = #"{"ingredients":[{"unit":"g","amount":"200","name":"Mehl"}],"id":"a"}"#
        let row = try JSONDecoder().decode(SyncRow.self, from: Data(fromServer.utf8))
        let local: SyncRow = [
            "id": .string("a"),
            "ingredients": .array([.object(["name": .string("Mehl"), "amount": .string("200"), "unit": .string("g")])]),
        ]
        XCTAssertEqual(row, local)
        XCTAssertEqual(SyncFingerprint.of(row), SyncFingerprint.of(local))
        // Sortiert auch innerhalb der Liste geschrieben.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let text = String(decoding: try encoder.encode(local), as: UTF8.self)
        XCTAssertEqual(text, #"{"id":"a","ingredients":[{"amount":"200","name":"Mehl","unit":"g"}]}"#)
    }

    func testOrderOfTheListCounts() {
        guard case let .array(items) = ingredients else { return XCTFail() }
        let swapped: SyncRow = ["ingredients": .array(items.reversed())]
        XCTAssertNotEqual(SyncFingerprint.of(swapped), SyncFingerprint.of(["ingredients": ingredients]))
    }

    func testWholeNumbersFromTheServerReadAsInt() throws {
        let row = try JSONDecoder().decode(SyncRow.self, from: Data(#"{"steps":[{"duration_seconds":90.0}]}"#.utf8))
        let step = try XCTUnwrap(row.array("steps")?.first?.objectValue)
        XCTAssertEqual(step["duration_seconds"]?.intValue, 90)
        XCTAssertNil(row.array("missing"))
        let text: SyncRow = ["steps": .string("x")]
        XCTAssertNil(text.array("steps"))
    }

    func testScalarColumnsDecodeAsBefore() throws {
        let row = try JSONDecoder().decode(
            SyncRow.self,
            from: Data(#"{"a":null,"b":true,"c":3,"d":1.25,"e":"text","f":"2026-12-18T10:00:00+00:00"}"#.utf8)
        )
        XCTAssertEqual(row["a"], .null)
        XCTAssertEqual(row["b"], .bool(true))
        XCTAssertEqual(row["c"], .int(3))
        XCTAssertEqual(row["d"], .number(Decimal(string: "1.25")!))
        XCTAssertEqual(row["e"], .string("text"))
        XCTAssertEqual(row["f"], .string("2026-12-18T10:00:00+00:00"))
    }

    func testFingerprintOfJSONMatchesSortedEncoding() {
        // Dieselbe Rechnung wie bisher (`testFingerprintIsUnchanged`), jetzt mit Listen.
        let row: SyncRow = ["id": .string("a"), "ingredients": ingredients]
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(row)) ?? Data()
        let reference = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(SyncFingerprint.of(row), reference)
    }
}

@MainActor
final class SyncStateGroupTests: XCTestCase {
    func testOlderStateFileKeepsItsCursorsAndKnowsNoRecipes() throws {
        let old = #"{"cursor":42,"householdCursors":{"h":7},"fingerprints":{},"parents":{"shopping_list_items/x":"l"},"format":5}"#
        let state = try JSONDecoder().decode(SyncState.self, from: Data(old.utf8))
        XCTAssertFalse(state.recipesAvailable)
        XCTAssertEqual(state.groupCursors, [:])
        XCTAssertEqual(state.syncedGroups, [.lists])
        XCTAssertEqual(state.cursor(of: .lists, household: nil), 42)
        XCTAssertEqual(state.cursor(of: .lists, household: "h"), 7)
        XCTAssertEqual(state.cursor(of: .recipes, household: nil), 0)
        XCTAssertEqual(state.rememberedParents(of: .shoppingItems, id: "x").map(\.id), ["l"])
    }

    func testGroupCursorsAreSeparate() throws {
        var state = SyncState()
        state.setCursor(10, of: .lists, household: nil)
        state.setCursor(3, of: .recipes, household: nil)
        state.setCursor(5, of: .recipes, household: "h")
        XCTAssertEqual(state.cursor, 10)
        XCTAssertEqual(state.cursor(of: .recipes, household: nil), 3)
        XCTAssertEqual(state.cursor(of: .recipes, household: "h"), 5)
        XCTAssertEqual(state.householdsWithGroupCursors, ["h"])

        let copy = try JSONDecoder().decode(SyncState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(copy, state)

        state.forgetGroupCursors(household: "h")
        XCTAssertEqual(state.cursor(of: .recipes, household: "h"), 0)
        XCTAssertEqual(state.cursor(of: .recipes, household: nil), 3)
        XCTAssertTrue(state.householdsWithGroupCursors.isEmpty)

        state.recipesAvailable = true
        XCTAssertEqual(state.syncedGroups, [.lists, .recipes])
    }

    func testListsKeepTheirParentUnderTheirOwnKey() {
        var state = SyncState()
        let list = UUID()
        state.rememberParents(of: .todoTasks, id: "t", row: ["list_id": SyncFormat.value(list)])
        // Wie bisher: "Tabelle/ID" zur ID der Liste, damit ältere Stände passen.
        XCTAssertEqual(state.parents, ["todo_tasks/t": SyncFormat.key(list)])
        XCTAssertEqual(state.rememberedParents(of: .todoTasks, id: "t").first?.table, .todoLists)
        state.forgetParents(of: .todoTasks, id: "t")
        XCTAssertTrue(state.parents.isEmpty)
    }

    func testListGroupHoldsTheListTablesInOrder() {
        XCTAssertEqual(SyncTableGroup.lists.tables,
                       [.shoppingLists, .shoppingItems, .shoppingHistory, .todoLists, .todoTasks])
        for table in SyncTable.allCases {
            for parent in table.parents {
                let tables = table.group.tables
                XCTAssertLessThan(tables.firstIndex(of: parent.table)!, tables.firstIndex(of: table)!,
                                  "Eltern vor ihren Einträgen: \(table)")
            }
        }
    }
}
#endif
