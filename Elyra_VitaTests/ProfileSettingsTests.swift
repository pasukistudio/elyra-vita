@testable import Elyra_Vita
import HealthKit
import PasukiUI
import SwiftUI
import UIKit
import UserNotifications
import XCTest

// MARK: - Profil

@MainActor
final class ProfileSettingsTests: XCTestCase {
    func testInitials() {
        XCTAssertEqual(ProfileInitials.make(from: "Pascal"), "P")
        XCTAssertEqual(ProfileInitials.make(from: "  mira  lange "), "ML")
        XCTAssertEqual(ProfileInitials.make(from: "Anna-Lena Maria Schulz"), "AS")
        XCTAssertNil(ProfileInitials.make(from: "   "))
        XCTAssertNil(ProfileInitials.make(from: "123"))
    }

    func testHealthStateFromWriteStatus() {
        XCTAssertEqual(HealthConnectionState.from(isAvailable: false, writeStatuses: [.sharingAuthorized]), .unavailable)
        XCTAssertEqual(HealthConnectionState.from(isAvailable: true, writeStatuses: [.notDetermined, .notDetermined]), .notConnected)
        XCTAssertEqual(HealthConnectionState.from(isAvailable: true, writeStatuses: [.sharingDenied, .sharingAuthorized]), .connected)
        XCTAssertEqual(HealthConnectionState.from(isAvailable: true, writeStatuses: [.sharingDenied, .notDetermined]), .denied)
        XCTAssertTrue(HealthConnectionState.notConnected.canRequest)
        XCTAssertFalse(HealthConnectionState.denied.canRequest)
    }

    func testReminderStateFromNotificationStatus() {
        XCTAssertEqual(ReminderPermissionState(.authorized), .allowed)
        XCTAssertEqual(ReminderPermissionState(.provisional), .allowed)
        XCTAssertEqual(ReminderPermissionState(.denied), .denied)
        XCTAssertEqual(ReminderPermissionState(.notDetermined), .notDetermined)
    }

    /// Das Häkchen auf einem Farbfeld ist auf jeder Farbe lesbar (mindestens 3:1).
    func testSwatchCheckmarkIsReadable() {
        let traits = UITraitCollection(userInterfaceStyle: .light)
        for preset in PasukiColorPreset.allCases {
            let fill = UIColor(PresetColorSelectionView.swatchColor(for: preset)).resolvedColor(with: traits)
            let mark = UIColor(PresetColorSelectionView.swatchColor(for: preset).vitaOnColor).resolvedColor(with: traits)
            XCTAssertGreaterThanOrEqual(VitaContrast.ratio(fill, mark), 3, "\(preset)")
        }
    }
}
