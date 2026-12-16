@testable import Elyra_Vita
import Foundation
import SwiftData
import XCTest

/// Fehler aus der Durchsicht von Code und Bedienung (Issue 196).
@MainActor
final class ReviewBugTests: XCTestCase {
    private var containers: [ModelContainer] = []

    private func makeContainer() throws -> ModelContainer {
        let container = try TestStore.inMemory()
        containers.append(container)
        return container
    }

    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        calendar.locale = Locale(identifier: "de_DE")
        calendar.firstWeekday = 2
        return calendar
    }

    private func day(_ day: Int) -> Date {
        berlin.date(from: DateComponents(year: 2026, month: 12, day: day)) ?? .distantPast
    }

    // MARK: - Uhr: spät ankommender Haken

    func testLateWatchToggleDoesNotOverrideNewerChange() throws {
        let context = ModelContext(try makeContainer())
        let list = ShoppingList(name: "Einkauf")
        let item = ShoppingListItem(listID: list.id, name: "Milch")
        context.insert(list)
        context.insert(item)
        try context.save()

        // Auf der Uhr vor einer Minute abgehakt, auf dem iPhone danach geändert.
        let tappedAt = Date().addingTimeInterval(-60)
        item.update(note: "fettarm")
        try context.save()
        let late = WatchListToggle(kind: .shopping, itemID: item.id, isDone: true, changedAt: tappedAt)
        XCTAssertFalse(WatchListIntake.apply(late, in: context))
        XCTAssertFalse(item.isCompleted)

        // Ein neuer Haken gilt; ältere Uhren schicken keinen Zeitstempel und gelten weiter.
        let fresh = WatchListToggle(kind: .shopping, itemID: item.id, isDone: true, changedAt: Date().addingTimeInterval(1))
        XCTAssertTrue(WatchListIntake.apply(fresh, in: context))
        XCTAssertTrue(item.isCompleted)
        XCTAssertTrue(WatchListIntake.apply(WatchListToggle(kind: .shopping, itemID: item.id, isDone: false), in: context))
        XCTAssertFalse(item.isCompleted)
    }

    func testToggleFromOlderWatchWithoutTimestampDecodes() throws {
        let id = UUID(), itemID = UUID()
        let json = #"{"id":"\#(id.uuidString)","kind":"todo","itemID":"\#(itemID.uuidString)","isDone":true}"#
        let toggle = try JSONDecoder().decode(WatchListToggle.self, from: Data(json.utf8))
        XCTAssertEqual(toggle.itemID, itemID)
        XCTAssertNil(toggle.changedAt)
        XCTAssertFalse(toggle.isOutdated(comparedTo: .now))
    }

    func testWatchToggleStartsListSyncInsideTheMessage() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let list = ShoppingList(name: "Einkauf")
        let item = ShoppingListItem(listID: list.id, name: "Brot")
        context.insert(list)
        context.insert(item)
        try context.save()

        var syncs = 0
        let connector = WatchConnector(
            transport: FakeWatchTransport(),
            health: WeightHealthWriter(store: nil),
            waterHealth: WaterHealthWriter(store: nil),
            pendingDefaults: UserDefaults(suiteName: "ReviewBugTests-\(UUID().uuidString)") ?? .standard,
            syncLists: { syncs += 1 }
        )
        connector.attach(context: context)
        await connector.process(WatchListToggle(kind: .shopping, itemID: item.id, isDone: true, changedAt: .now))
        XCTAssertTrue(item.isCompleted)
        XCTAssertEqual(syncs, 1)
        // Unbekannter Eintrag: nichts geändert, kein Abgleich.
        await connector.process(WatchListToggle(kind: .shopping, itemID: UUID(), isDone: true))
        XCTAssertEqual(syncs, 1)
    }

    func testDuplicateTaskIDsDoNotCrashWatchChores() {
        let list = TodoList(name: "Haushalt")
        let task = TodoTask(listID: list.id, title: "Bad putzen")
        _ = WatchListIntake.choreItems([task, task], completions: [], today: "2026-12-16")
    }

    // MARK: - Abgleich während eines Laufs

    func testSavesDuringSyncRunAgainWithoutEndlessLoop() {
        // Gespeichert während eines gewöhnlichen Laufs: noch einmal.
        XCTAssertTrue(SyncCoordinator.needsRunAfterSaves(savedDuringSync: true, afterSaves: false, uploaded: 0))
        // Der Nachlauf hat etwas hochgeladen und es wurde wieder gespeichert: noch einmal.
        XCTAssertTrue(SyncCoordinator.needsRunAfterSaves(savedDuringSync: true, afterSaves: true, uploaded: 2))
        // Nachlauf ohne Upload: Die Speicherung war der Abgleich selbst, Schluss.
        XCTAssertFalse(SyncCoordinator.needsRunAfterSaves(savedDuringSync: true, afterSaves: true, uploaded: 0))
        XCTAssertFalse(SyncCoordinator.needsRunAfterSaves(savedDuringSync: false, afterSaves: false, uploaded: 5))
    }

    // MARK: - Mitteilung „Erledigt“

    func testDoneFromNotificationBooksReminderDayAndReschedules() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let habit = Habit(name: "Lesen")
        context.insert(habit)
        try context.save()

        let reminder = Calendar.current.date(byAdding: .day, value: -1, to: .now) ?? .now
        var rescheduled = 0
        let outcome = await HabitNotificationActionHandler.handle(
            actionIdentifier: HabitNotificationAction.done,
            habitID: habit.id.uuidString,
            title: "",
            body: "",
            notificationIdentifier: "test-reminder-day",
            reminderDate: reminder,
            makeContainer: { container },
            reschedule: { _ in rescheduled += 1 }
        )

        XCTAssertEqual(outcome, .completed)
        XCTAssertEqual(rescheduled, 1)
        let completion = try XCTUnwrap(ModelContext(container).fetch(FetchDescriptor<HabitCompletion>()).first)
        XCTAssertTrue(Calendar.current.isDate(completion.day, inSameDayAs: reminder))
    }

    // MARK: - Pausen und Einkauf

    func testFullyPausedPeriodShowsNoEmptyBar() {
        let weekly = Habit(name: "Laufen", recurrence: .weekly, anchorDate: .distantPast)
        weekly.targetCount = 3
        // Woche 14.–20.12.2026 ganz pausiert.
        weekly.pausesRaw = Habit.encodePauses([HabitPause(start: day(14), end: day(20))], calendar: berlin)
        XCTAssertNil(HabitProgress.period(for: weekly, on: day(16), completionDays: [], calendar: berlin))
        // Trotz Pause abgehakt: der Stand bleibt sichtbar.
        let period = HabitProgress.period(for: weekly, on: day(16), completionDays: [day(15)], calendar: berlin)
        XCTAssertEqual(period?.done, 1)
        XCTAssertEqual(period?.target, 3)
    }

    func testShoppingItemNeverGetsZeroQuantity() throws {
        let context = ModelContext(try makeContainer())
        let listID = UUID()
        let item = try XCTUnwrap(ShoppingListEditing.add(name: "Milch", quantity: 0, unit: "l", to: listID, in: context))
        XCTAssertEqual(item.quantity, 1)
    }

    // MARK: - Zählen „offen“

    func testOnlyOpenCountingSectionsShowACount() {
        XCTAssertEqual(ChoreSection.allCases.filter(\.countsAsOpen), [.due, .other])
    }

    // MARK: - Buchungstag

    func testBookingTimestampKeepsDayAndTakesTime() throws {
        let now = try XCTUnwrap(berlin.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 13, minute: 5)))
        let stamp = BookingDay.timestamp(on: day(14), now: now, calendar: berlin)
        XCTAssertTrue(berlin.isDate(stamp, inSameDayAs: day(14)))
        XCTAssertEqual(berlin.component(.hour, from: stamp), 13)
        XCTAssertEqual(berlin.component(.minute, from: stamp), 5)
    }
}
