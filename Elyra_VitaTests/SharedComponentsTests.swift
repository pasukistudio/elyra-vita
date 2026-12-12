import SwiftUI
import XCTest

@testable import Elyra_Vita

@MainActor
final class SharedComponentsTests: XCTestCase {
    func testAmountShowsAtMostTwoFractionDigits() {
        XCTAssertEqual(VitaFormat.amount(1.5), "1,5")
        XCTAssertEqual(VitaFormat.amount(2), "2")
        XCTAssertEqual(VitaFormat.amount(0.25), "0,25")
        XCTAssertEqual(VitaFormat.amount(1000), "1.000")
    }

    func testSignedUsesTypographicMinus() {
        XCTAssertEqual(VitaFormat.signed(0.4), "+0,4")
        XCTAssertEqual(VitaFormat.signed(-1.2), "−1,2")
    }

    func testClosingAWindowClearsTheValue() {
        var message: String? = "Fehler"
        let binding = Binding(get: { message }, set: { message = $0 }).isPresent

        XCTAssertTrue(binding.wrappedValue)
        binding.wrappedValue = true
        XCTAssertEqual(message, "Fehler")
        binding.wrappedValue = false
        XCTAssertNil(message)
        XCTAssertFalse(binding.wrappedValue)
    }
}
