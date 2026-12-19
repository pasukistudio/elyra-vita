@testable import Elyra_Vita
import Foundation
import SwiftData
import XCTest

/// Feste IDs der Gewohnheits-Abschlüsse und die einmalige Umstellung des
/// Bestands (#27).
@MainActor
final class HabitCompletionIDTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUpWithError() throws {
        container = try TestStore.inMemory()
        context = ModelContext(container)
        suiteName = "HabitCompletionIDTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        context = nil
        container = nil
    }

    // MARK: - Hilfen

    private func calendar(_ identifier: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: identifier)!
        return calendar
    }

    private var berlin: Calendar { calendar("Europe/Berlin") }
    private var newYork: Calendar { calendar("America/New_York") }
    private var auckland: Calendar { calendar("Pacific/Auckland") }

    private func date(_ day: Int, _ hour: Int = 0, month: Int = 12, in calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func makeHabit(_ name: String = "Lesen") -> Habit {
        let habit = Habit(name: name, anchorDate: date(1, in: berlin))
        context.insert(habit)
        return habit
    }

    /// Abschluss wie aus einem älteren App-Stand: zufällige ID, Tagesbeginn in
    /// der Zeitzone von `calendar`.
    @discardableResult
    private func legacy(
        _ habit: Habit, day: Int, month: Int = 12, savedIn calendar: Calendar, completedAt: Date? = nil
    ) -> HabitCompletion {
        let completion = HabitCompletion(habitID: habit.id, day: .now)
        completion.id = UUID()
        completion.day = date(day, month: month, in: calendar)
        if let completedAt {
            completion.completedAt = completedAt
            completion.createdAt = completedAt
            completion.updatedAt = completedAt
        }
        context.insert(completion)
        return completion
    }

    private func all(_ context: ModelContext? = nil) throws -> [HabitCompletion] {
        try (context ?? self.context).fetch(FetchDescriptor<HabitCompletion>())
    }

    private func stable(_ habit: Habit, _ day: String) -> UUID {
        HabitCompletion.stableID(habitID: habit.id, day: day)
    }

    // MARK: - Feste ID

    /// Dieselben Werte muss später `private.habit_completion_id` auf dem
    /// Server liefern (Prüfskript `check-habits.sql`).
    func testStableIDMatchesReferenceValues() throws {
        let habit = try XCTUnwrap(UUID(uuidString: "00000000-0000-4000-8000-000000000001"))
        XCTAssertEqual(SyncFormat.key(HabitCompletion.stableID(habitID: habit, day: "2026-12-18")),
                       "a57a6d7d-7747-2575-b14e-17c682a1c409")
        XCTAssertEqual(SyncFormat.key(HabitCompletion.stableID(habitID: habit, day: "2026-12-19")),
                       "f17c719e-a25c-2288-0dae-207d54c3e3c7")
        XCTAssertEqual(SyncFormat.key(HabitCompletion.stableID(habitID: habit, day: "2000-01-01")),
                       "f4b0bb9f-eefc-2842-267f-4963c16888a2")
    }

    func testStableIDIsDeterministicAndDistinct() {
        let first = UUID()
        let second = UUID()
        XCTAssertEqual(HabitCompletion.stableID(habitID: first, day: "2026-12-18"),
                       HabitCompletion.stableID(habitID: first, day: "2026-12-18"))
        XCTAssertNotEqual(HabitCompletion.stableID(habitID: first, day: "2026-12-18"),
                          HabitCompletion.stableID(habitID: first, day: "2026-12-19"))
        XCTAssertNotEqual(HabitCompletion.stableID(habitID: first, day: "2026-12-18"),
                          HabitCompletion.stableID(habitID: second, day: "2026-12-18"))
    }

    func testStableIDFromDateUsesCalendarDay() {
        let habit = UUID()
        let evening = date(18, 23, in: berlin)
        XCTAssertEqual(HabitCompletion.stableID(habitID: habit, day: evening, calendar: berlin),
                       HabitCompletion.stableID(habitID: habit, day: "2026-12-18"))
        // Dieselbe Uhrzeit ist in Auckland schon der 19.
        XCTAssertEqual(HabitCompletion.stableID(habitID: habit, day: evening, calendar: auckland),
                       HabitCompletion.stableID(habitID: habit, day: "2026-12-19"))
    }

    func testNewCompletionGetsStableID() {
        let habit = makeHabit()
        let completion = HabitCompletion(habitID: habit.id, day: date(18, 15, in: berlin), calendar: berlin)
        XCTAssertEqual(completion.id, stable(habit, "2026-12-18"))
        XCTAssertEqual(completion.day, date(18, in: berlin))
        XCTAssertEqual(completion.expectedID(in: berlin), completion.id)
    }

    func testExpectedIDSurvivesTimeZoneChange() {
        let habit = makeHabit()
        let completion = HabitCompletion(habitID: habit.id, day: date(18, 9, in: berlin), calendar: berlin)
        for calendar in [newYork, auckland, self.calendar("UTC"), self.calendar("Pacific/Honolulu")] {
            XCTAssertEqual(completion.expectedID(in: calendar), stable(habit, "2026-12-18"))
        }
    }

    // MARK: - Abhaken

    func testSetDoneUsesStableIDAndUndoRedoKeepsIt() throws {
        let habit = makeHabit()
        let day = date(18, 10, in: berlin)
        let now = date(18, 12, in: berlin)
        XCTAssertTrue(HabitCompletionStore.setDone(true, habit: habit, day: day, completions: [], in: context,
                                                   calendar: berlin, now: now))
        try context.save()
        XCTAssertEqual(try all().map(\.id), [stable(habit, "2026-12-18")])

        XCTAssertTrue(HabitCompletionStore.setDone(false, habit: habit, day: day, completions: try all(), in: context,
                                                   calendar: berlin, now: now))
        try context.save()
        XCTAssertTrue(try all().isEmpty)

        XCTAssertTrue(HabitCompletionStore.setDone(true, habit: habit, day: day, completions: try all(), in: context,
                                                   calendar: berlin, now: now))
        try context.save()
        XCTAssertEqual(try all().map(\.id), [stable(habit, "2026-12-18")])
    }

    func testSetDoneInOtherTimeZoneUsesThatCalendarDay() throws {
        let habit = makeHabit()
        let now = date(18, 20, in: newYork)
        HabitCompletionStore.setDone(true, habit: habit, day: now, completions: [], in: context,
                                     calendar: newYork, now: now)
        try context.save()
        // 20 Uhr in New York ist in Berlin schon der 19.; zählt der Tag in New York.
        XCTAssertEqual(try all().map(\.id), [stable(habit, "2026-12-18")])
    }

    func testWatchPathUsesStableID() throws {
        let habit = Habit(name: "Lesen", recurrence: .daily, anchorDate: .now.addingTimeInterval(-86400))
        context.insert(habit)
        try context.save()
        let request = WatchHabitRequest(habitID: habit.id, day: .now, isDone: true)
        XCTAssertTrue(WatchHabitIntake.apply(request, in: context))
        let completion = try XCTUnwrap(try all().first)
        XCTAssertEqual(completion.id, HabitCompletion.stableID(habitID: habit.id, day: .now))

        // Zurücknehmen und wieder Abhaken von der Uhr: dieselbe ID.
        XCTAssertTrue(WatchHabitIntake.apply(WatchHabitRequest(habitID: habit.id, day: .now, isDone: false), in: context))
        XCTAssertTrue(try all().isEmpty)
        XCTAssertTrue(WatchHabitIntake.apply(request, in: context))
        XCTAssertEqual(try all().map(\.id), [HabitCompletion.stableID(habitID: habit.id, day: .now)])
    }

    func testHealthAutomationUsesStableID() throws {
        let now = date(18, 14, in: berlin)
        let habit = Habit(name: "Gehen", recurrence: .daily, anchorDate: date(1, in: berlin))
        habit.autoMetricRaw = HabitAutoMetric.steps.rawValue
        habit.autoTarget = 8000
        context.insert(habit)
        let checked = try HabitAutoCheck.apply(values: [.steps: 9000], in: context, now: now, calendar: berlin)
        XCTAssertEqual(checked.map(\.id), [habit.id])
        XCTAssertEqual(try all().map(\.id), [stable(habit, "2026-12-18")])
    }

    // MARK: - Umstellen des Bestands

    func testNormalizeEmptyStoreDoesNothing() throws {
        XCTAssertEqual(try HabitCompletionStore.normalize(in: context, calendar: berlin), HabitCompletionCleanup())
        XCTAssertFalse(context.hasChanges)
    }

    func testNormalizeGivesLegacyCompletionsStableIDs() throws {
        let habit = makeHabit()
        legacy(habit, day: 17, savedIn: berlin)
        legacy(habit, day: 18, savedIn: berlin)
        try context.save()

        let result = try HabitCompletionStore.normalize(in: context, calendar: berlin)
        try context.save()
        XCTAssertEqual(result, HabitCompletionCleanup(renamed: 2, removed: 0))
        XCTAssertEqual(Set(try all().map(\.id)), [stable(habit, "2026-12-17"), stable(habit, "2026-12-18")])
        // Der Tag selbst bleibt, wie er gespeichert war.
        XCTAssertEqual(Set(try all().map(\.day)), [date(17, in: berlin), date(18, in: berlin)])
    }

    func testNormalizeMergesDuplicatesKeepingEarliest() throws {
        let habit = makeHabit()
        let early = date(18, 8, in: berlin)
        legacy(habit, day: 18, savedIn: berlin, completedAt: early.addingTimeInterval(3600))
        legacy(habit, day: 18, savedIn: berlin, completedAt: early)
        legacy(habit, day: 18, savedIn: berlin, completedAt: early.addingTimeInterval(60))
        try context.save()

        let result = try HabitCompletionStore.normalize(in: context, calendar: berlin)
        try context.save()
        XCTAssertEqual(result, HabitCompletionCleanup(renamed: 1, removed: 2))
        let left = try all()
        XCTAssertEqual(left.count, 1)
        XCTAssertEqual(left.first?.id, stable(habit, "2026-12-18"))
        XCTAssertEqual(left.first?.completedAt, early)
        XCTAssertEqual(left.first?.createdAt, early)
    }

    func testNormalizeKeepsOtherHabitsAndDaysApart() throws {
        let reading = makeHabit("Lesen")
        let walking = makeHabit("Gehen")
        legacy(reading, day: 18, savedIn: berlin)
        legacy(walking, day: 18, savedIn: berlin)
        legacy(reading, day: 17, savedIn: berlin)
        try context.save()

        let result = try HabitCompletionStore.normalize(in: context, calendar: berlin)
        XCTAssertEqual(result.removed, 0)
        XCTAssertEqual(try all().count, 3)
    }

    func testNormalizeIsIdempotent() throws {
        let habit = makeHabit()
        legacy(habit, day: 18, savedIn: berlin)
        legacy(habit, day: 18, savedIn: berlin)
        try context.save()
        _ = try HabitCompletionStore.normalize(in: context, calendar: berlin)
        try context.save()
        let ids = try all().map(\.id)

        XCTAssertEqual(try HabitCompletionStore.normalize(in: context, calendar: berlin), HabitCompletionCleanup())
        XCTAssertFalse(context.hasChanges)
        XCTAssertEqual(try all().map(\.id), ids)
    }

    func testNormalizeLeavesNewCompletionsUntouched() throws {
        let habit = makeHabit()
        context.insert(HabitCompletion(habitID: habit.id, day: date(18, in: berlin), calendar: berlin))
        try context.save()
        XCTAssertEqual(try HabitCompletionStore.normalize(in: context, calendar: berlin), HabitCompletionCleanup())
    }

    /// Bestand aus mehreren Zeitzonen: dieselbe ID, egal wo umgestellt wird;
    /// derselbe Kalendertag aus zwei Zeitzonen wird einer.
    func testNormalizeAcrossTimeZones() throws {
        let habit = makeHabit()
        legacy(habit, day: 18, savedIn: berlin)
        legacy(habit, day: 18, savedIn: newYork)
        legacy(habit, day: 17, savedIn: auckland)
        legacy(habit, day: 16, savedIn: newYork)
        try context.save()

        let result = try HabitCompletionStore.normalize(in: context, calendar: auckland)
        try context.save()
        XCTAssertEqual(result.removed, 1)
        let expected: Set<UUID> = [stable(habit, "2026-12-16"), stable(habit, "2026-12-17"), stable(habit, "2026-12-18")]
        XCTAssertEqual(Set(try all().map(\.id)), expected)

        // Später in einer anderen Zeitzone: nichts mehr zu tun.
        XCTAssertEqual(try HabitCompletionStore.normalize(in: context, calendar: newYork), HabitCompletionCleanup())
        XCTAssertEqual(Set(try all().map { $0.expectedID(in: berlin) }), expected)
    }

    /// Ein schon fest abgehakter Tag und ein alter Doppelter desselben Tages.
    func testNormalizeMergesLegacyIntoStableCompletion() throws {
        let habit = makeHabit()
        let stableOne = HabitCompletion(habitID: habit.id, day: date(18, in: berlin), calendar: berlin)
        stableOne.completedAt = date(18, 12, in: berlin)
        context.insert(stableOne)
        legacy(habit, day: 18, savedIn: berlin, completedAt: date(18, 9, in: berlin))
        try context.save()

        let result = try HabitCompletionStore.normalize(in: context, calendar: berlin)
        try context.save()
        XCTAssertEqual(result.removed, 1)
        let left = try all()
        XCTAssertEqual(left.map(\.id), [stable(habit, "2026-12-18")])
        XCTAssertEqual(left.first?.completedAt, date(18, 9, in: berlin))
    }

    func testNormalizeKeepsHealthAutomationState() throws {
        let habit = makeHabit("Gehen")
        habit.autoMetricRaw = HabitAutoMetric.steps.rawValue
        habit.autoTarget = 8000
        habit.autoCheckedDay = date(18, in: berlin)
        legacy(habit, day: 18, savedIn: berlin)
        try context.save()

        _ = try HabitCompletionStore.normalize(in: context, calendar: berlin)
        try context.save()
        XCTAssertEqual(habit.autoCheckedDay, date(18, in: berlin))
        XCTAssertEqual(try all().map(\.id), [stable(habit, "2026-12-18")])
        // Die Automatik hakt danach nicht noch einmal ab.
        let checked = try HabitAutoCheck.apply(values: [.steps: 9000], in: context,
                                               now: date(18, 14, in: berlin), calendar: berlin)
        XCTAssertTrue(checked.isEmpty)
        XCTAssertEqual(try all().count, 1)
    }

    func testRemoveDuplicatesAlsoGivesStableIDs() throws {
        let habit = makeHabit()
        legacy(habit, day: 18, savedIn: berlin)
        try context.save()
        XCTAssertTrue(try HabitCompletionStore.removeDuplicates(in: context, calendar: berlin))
        XCTAssertFalse(try HabitCompletionStore.removeDuplicates(in: context, calendar: berlin))
    }

    // MARK: - Einmal beim Start

    func testMigrationRunsOnceAndSaves() throws {
        let habit = makeHabit()
        legacy(habit, day: 18, savedIn: berlin)
        legacy(habit, day: 18, savedIn: berlin)
        legacy(habit, day: 17, savedIn: berlin)
        try context.save()

        let outcome = HabitCompletionMigration.runIfNeeded(container: container, defaults: defaults, calendar: berlin)
        XCTAssertEqual(outcome, .done(HabitCompletionCleanup(renamed: 2, removed: 1)))
        XCTAssertTrue(defaults.bool(forKey: HabitCompletionMigration.doneKey))

        // Gespeichert: ein frischer Kontext sieht die festen IDs.
        let fresh = ModelContext(container)
        XCTAssertEqual(Set(try all(fresh).map(\.id)), [stable(habit, "2026-12-17"), stable(habit, "2026-12-18")])

        // Zweiter Start: nichts mehr zu tun.
        XCTAssertEqual(HabitCompletionMigration.runIfNeeded(container: container, defaults: defaults, calendar: berlin),
                       .alreadyDone)
    }

    func testMigrationOnEmptyStoreSetsMarker() {
        let outcome = HabitCompletionMigration.runIfNeeded(container: container, defaults: defaults, calendar: berlin)
        XCTAssertEqual(outcome, .done(HabitCompletionCleanup()))
        XCTAssertTrue(defaults.bool(forKey: HabitCompletionMigration.doneKey))
    }

    /// Scheitert das Speichern, bleibt alles wie vorher und der Merker fehlt;
    /// beim nächsten Start geht es von vorn los.
    func testMigrationFailureChangesNothingAndRetries() throws {
        let habit = makeHabit()
        let first = legacy(habit, day: 18, savedIn: berlin)
        let second = legacy(habit, day: 18, savedIn: berlin)
        try context.save()
        let before = Set([first.id, second.id])

        struct Broken: Error {}
        let outcome = HabitCompletionMigration.runIfNeeded(
            container: container, defaults: defaults, calendar: berlin, save: { _ in throw Broken() }
        )
        XCTAssertEqual(outcome, .failed)
        XCTAssertFalse(defaults.bool(forKey: HabitCompletionMigration.doneKey))
        XCTAssertEqual(Set(try all(ModelContext(container)).map(\.id)), before)

        XCTAssertEqual(HabitCompletionMigration.runIfNeeded(container: container, defaults: defaults, calendar: berlin),
                       .done(HabitCompletionCleanup(renamed: 1, removed: 1)))
        XCTAssertEqual(try all(ModelContext(container)).map(\.id), [stable(habit, "2026-12-18")])
    }

    // MARK: - Abgleich: Gruppen nur persönlich

    func testExistingGroupsRunInEveryScope() {
        var state = SyncState()
        state.recipesAvailable = true
        XCTAssertFalse(SyncTableGroup.lists.isPersonalOnly)
        XCTAssertFalse(SyncTableGroup.recipes.isPersonalOnly)
        XCTAssertEqual(state.syncedGroups(household: nil), state.syncedGroups)
        XCTAssertEqual(state.syncedGroups(household: "haushalt"), state.syncedGroups)
    }
}
