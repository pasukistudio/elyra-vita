#if DEBUG
    import AuthenticationServices
    @testable import Elyra_Vita
    import XCTest

    @MainActor
    final class AccountDeletionTests: XCTestCase {
        func testOnlyRowsOfSharedHouseholdsLeaveTheDevice() {
            var state = SyncState()
            state.householdOf = [
                "\(SyncTable.shoppingLists.rawValue)/a": "with-others",
                "\(SyncTable.shoppingItems.rawValue)/b": "with-others",
                "\(SyncTable.todoLists.rawValue)/c": "alone",
            ]

            let rows = AccountDeletion.sharedRows(in: state, households: ["with-others"])

            XCTAssertEqual(rows, [.shoppingLists: ["a"], .shoppingItems: ["b"]])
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
