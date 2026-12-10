#if DEBUG
import XCTest
@testable import Elyra_Vita

@MainActor
final class AccountServiceTests: XCTestCase {
    func testNonceIsRandomAndHashMatchesKnownValue() {
        XCTAssertNotEqual(AccountService.makeNonce(), AccountService.makeNonce())
        XCTAssertEqual(AccountService.makeNonce().count, 64)
        XCTAssertEqual(
            AccountService.sha256("abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }

    func testSignInStaysOffUntilTheKeyIsSet() {
        // Ohne Schlüssel ist die Anmeldung aus, mit Schlüssel an.
        let key = BackendClient.publishableKey
        XCTAssertEqual(BackendClient.isConfigured, !key.isEmpty)
        XCTAssertEqual(AccountService().isAvailable, !key.isEmpty)
    }
}
#endif
