#if DEBUG
    import AuthenticationServices
    @testable import Elyra_Vita
    import XCTest

    @MainActor
    final class AccountDeletionTests: XCTestCase {
        func testOnlyRowsOfSoleHouseholdsStayOnTheDevice() {
            var state = SyncState()
            state.householdOf = [
                "\(SyncTable.shoppingLists.rawValue)/a": "with-others",
                "\(SyncTable.shoppingItems.rawValue)/b": "with-others",
                "\(SyncTable.todoLists.rawValue)/c": "alone",
                "\(SyncTable.todoTasks.rawValue)/d": "left-long-ago",
            ]

            let rows = AccountDeletion.rowsToRemove(in: state, soleHouseholds: ["alone"])

            XCTAssertEqual(rows, [.shoppingLists: ["a"], .shoppingItems: ["b"], .todoTasks: ["d"]])
        }

        func testForeignRowsOutliveADeletedAccount() throws {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = SyncStateStore(user: UUID(), directory: directory)

            try store.saveForeign(["shopping_lists/a"])
            try store.remove()

            XCTAssertEqual(SyncStateStore(user: UUID(), directory: directory).foreign(), ["shopping_lists/a"])
        }

        func testRevocationIsSkippedWithoutAppleSignIn() async throws {
            let result = try await AppleRevocation.run(usesApple: false, code: { "code" }, revoke: { _ in XCTFail("revoke") })

            XCTAssertEqual(result, .notNeeded)
        }

        func testFailedRevocationStillAllowsDeletion() async throws {
            let result = try await AppleRevocation.run(usesApple: true, code: { "code" }, revoke: { _ in throw URLError(.timedOut) })

            XCTAssertEqual(result, .failed)
        }

        func testCancellingAtAppleStopsTheDeletion() async {
            do {
                _ = try await AppleRevocation.run(
                    usesApple: true, code: { throw ASAuthorizationError(.canceled) }, revoke: { _ in }
                )
                XCTFail("Abbruch muss die Löschung aufhalten")
            } catch {
                XCTAssertEqual((error as? ASAuthorizationError)?.code, .canceled)
            }
        }
    }
#endif
