@testable import Elyra_Vita
import HealthKit
import PasukiUI
import SwiftUI
import UIKit
import UserNotifications
import XCTest

// MARK: - Erfassen-Blatt

@MainActor
final class CaptureSummaryTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)

    private func date(_ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    func testWaterCountsOnlySelectedDay() {
        let water = [
            WaterEntry(date: date(10), amount: 500),
            WaterEntry(date: date(11, hour: 8), amount: 250),
            WaterEntry(date: date(11, hour: 20), amount: 1000),
        ]
        let summary = CaptureSummary.make(
            water: water, weights: [], habits: [], completions: [],
            on: date(11), waterGoal: 2500, calendar: calendar
        )
        XCTAssertEqual(summary.waterTotal, 1250)
        XCTAssertEqual(summary.waterDetail, "1.250 von 2.500 ml")
    }

    func testLastWeightIgnoresLaterDays() {
        let weights = [
            WeightEntry(date: date(9), weightKilograms: 81.2),
            WeightEntry(date: date(11, hour: 7), weightKilograms: 80.6),
            WeightEntry(date: date(12), weightKilograms: 79.9),
        ]
        let summary = CaptureSummary.make(
            water: [], weights: weights, habits: [], completions: [],
            on: date(11), waterGoal: 2500, calendar: calendar
        )
        XCTAssertEqual(summary.lastWeight, 80.6)
        XCTAssertEqual(summary.weightDetail, "Zuletzt 80,6 kg")
    }

    func testWithoutWeightAsksForNewValue() {
        let summary = CaptureSummary(waterTotal: 0, waterGoal: 2500, lastWeight: nil, habitsDone: 0, habitsDue: 0)
        XCTAssertEqual(summary.weightDetail, "Neuer Messwert")
        XCTAssertEqual(summary.habitsDetail, "Nichts fällig")
    }

    func testWithoutAnyHabitInvitesToCreate() {
        let archived = Habit(name: "Alt", recurrence: .daily, anchorDate: date(1))
        archived.isArchived = true
        let summary = CaptureSummary.make(
            water: [], weights: [], habits: [archived], completions: [],
            on: date(11), waterGoal: 2500, calendar: calendar
        )
        XCTAssertEqual(summary.habitsDetail, "Noch keine angelegt")
    }

    func testHabitsCountDoneOfDue() {
        let reading = Habit(name: "Lesen", recurrence: .daily, anchorDate: date(1))
        let walking = Habit(name: "Gehen", recurrence: .daily, anchorDate: date(1))
        let archived = Habit(name: "Alt", recurrence: .daily, anchorDate: date(1))
        archived.isArchived = true
        let completions = [
            HabitCompletion(habitID: reading.id, day: calendar.startOfDay(for: date(11))),
            HabitCompletion(habitID: walking.id, day: calendar.startOfDay(for: date(10))),
        ]
        let summary = CaptureSummary.make(
            water: [], weights: [], habits: [reading, walking, archived], completions: completions,
            on: date(11), waterGoal: 2500, calendar: calendar
        )
        XCTAssertEqual(summary.habitsDue, 2)
        XCTAssertEqual(summary.habitsDone, 1)
        XCTAssertEqual(summary.habitsDetail, "1 von 2 erledigt")
    }
}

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

    /// Helle Akzentfarben (Türkis, Orange, eigenes Gelb) werden als Systemfarbe
    /// für Textknöpfe so abgedunkelt bzw. aufgehellt, dass sie 4,5:1 erreichen.
    func testAccentTintIsReadableInLightAndDark() {
        let accents: [Color] = [
            Color(hexString: PasukiColorPreset.teal.hex),
            Color(hexString: PasukiColorPreset.orange.hex),
            Color(hexString: "#FFD60A"),
            VitaBrand.color,
        ]
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            let card = UIColor.secondarySystemGroupedBackground.resolvedColor(with: traits)
            let page = UIColor.systemGroupedBackground.resolvedColor(with: traits)
            for accent in accents {
                let tint = UIColor(accent.vitaReadable).resolvedColor(with: traits)
                XCTAssertGreaterThanOrEqual(VitaContrast.ratio(tint, card), VitaContrast.minimumText - 0.01)
                XCTAssertGreaterThanOrEqual(VitaContrast.ratio(tint, page), VitaContrast.minimumText - 0.01)
            }
        }
    }

    /// Das Häkchen auf einem Farbfeld ist auf jeder Farbe lesbar (mindestens 3:1).
    func testSwatchCheckmarkIsReadable() {
        let traits = UITraitCollection(userInterfaceStyle: .light)
        for preset in PasukiColorPreset.allCases {
            let fill = UIColor(preset.color).resolvedColor(with: traits)
            let mark = UIColor(preset.color.vitaOnColor).resolvedColor(with: traits)
            XCTAssertGreaterThanOrEqual(VitaContrast.ratio(fill, mark), 3, "\(preset)")
        }
    }
}
