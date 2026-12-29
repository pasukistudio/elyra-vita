#if DEBUG
import ObjectiveC
import UserNotifications
import XCTest
@testable import Elyra_Vita

/// Antippen einer Mitteilung: iOS ruft den Abschluss-Block, und UIKit verlangt
/// dafür den Hauptthread. Kam er aus einem Hintergrund-Thread, stürzte die App ab.
@MainActor
final class NotificationResponderTests: XCTestCase {
    private typealias DidReceive = @convention(c) (
        AnyObject, Selector, UNUserNotificationCenter, UNNotificationResponse, @escaping @convention(block) () -> Void
    ) -> Void
    private typealias WillPresent = @convention(c) (
        AnyObject, Selector, UNUserNotificationCenter, UNNotification,
        @escaping @convention(block) (UNNotificationPresentationOptions) -> Void
    ) -> Void

    override func tearDown() {
        _ = NotificationRoute.take()
        super.tearDown()
    }

    func testAntippenRuftAbschlussAufDemHauptthread() throws {
        let response = try makeResponse(identifier: "chore-x-2026-12-16", action: UNNotificationDefaultActionIdentifier)
        let selector = NSSelectorFromString("userNotificationCenter:didReceiveNotificationResponse:withCompletionHandler:")
        let call = unsafeBitCast(
            try XCTUnwrap(class_getMethodImplementation(HabitNotificationResponder.self, selector)),
            to: DidReceive.self
        )
        let opened = expectation(forNotification: HabitNotificationAction.openSectionNotification, object: nil)
        let done = expectation(description: "Abschluss")
        nonisolated(unsafe) var onMain = false
        call(HabitNotificationResponder.shared, selector, .current(), response) {
            onMain = Thread.isMainThread
            done.fulfill()
        }
        wait(for: [opened, done], timeout: 5)
        XCTAssertTrue(onMain)
    }

    func testAnzeigenRuftAbschlussAufDemHauptthread() throws {
        let notification = try makeNotification(identifier: "habit-x")
        let selector = NSSelectorFromString("userNotificationCenter:willPresentNotification:withCompletionHandler:")
        let call = unsafeBitCast(
            try XCTUnwrap(class_getMethodImplementation(HabitNotificationResponder.self, selector)),
            to: WillPresent.self
        )
        let done = expectation(description: "Abschluss")
        nonisolated(unsafe) var onMain = false
        call(HabitNotificationResponder.shared, selector, .current(), notification) { _ in
            onMain = Thread.isMainThread
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertTrue(onMain)
    }

    /// Kaltstart: Die Antwort kommt, bevor die Oberfläche zuhört. Der Wunsch
    /// bleibt liegen, bis sie ihn abholt, und gilt nur einmal.
    func testWunschBleibtBisZumAbholen() {
        NotificationRoute.request(NotificationTarget(section: .habits), notifying: NotificationCenter())
        XCTAssertEqual(NotificationRoute.take(), NotificationTarget(section: .habits))
        XCTAssertNil(NotificationRoute.take())
    }

    // MARK: - Hilfen

    private func makeNotification(identifier: String) throws -> UNNotification {
        let request = UNNotificationRequest(identifier: identifier, content: UNNotificationContent(), trigger: nil)
        let make = NSSelectorFromString("notificationWithRequest:date:")
        let made = (UNNotification.self as AnyObject).perform(make, with: request, with: Date())
        return try XCTUnwrap(made?.takeUnretainedValue() as? UNNotification)
    }

    private func makeResponse(identifier: String, action: String) throws -> UNNotificationResponse {
        let notification = try makeNotification(identifier: identifier)
        let make = NSSelectorFromString("responseWithNotification:actionIdentifier:")
        let made = (UNNotificationResponse.self as AnyObject).perform(make, with: notification, with: action)
        return try XCTUnwrap(made?.takeUnretainedValue() as? UNNotificationResponse)
    }
}
#endif
