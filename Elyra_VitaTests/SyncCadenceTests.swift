import XCTest

@testable import Elyra_Vita

@MainActor
final class SyncCadenceTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func interval(_ freshness: SyncFreshness, failures: Int = 0, isLowPower: Bool = false) -> TimeInterval {
        SyncCadence.interval(freshness, failures: failures, isLowPower: isLowPower)
    }

    // MARK: Takt

    func testIntervalFollowsWhatIsVisible() {
        XCTAssertEqual(interval(.live), 45)
        XCTAssertEqual(interval(.glance), 120)
        XCTAssertEqual(interval(.idle), 300)
    }

    func testLowPowerModeAsksLessOften() {
        XCTAssertEqual(interval(.live, isLowPower: true), 90)
        XCTAssertEqual(interval(.glance, isLowPower: true), 240)
        XCTAssertEqual(interval(.idle, isLowPower: true), 600)
    }

    func testFailuresDoubleUpToALimit() {
        XCTAssertEqual((0 ... 4).map { interval(.live, failures: $0) }, [45, 90, 180, 180, 180])
        XCTAssertEqual((0 ... 3).map { interval(.idle, failures: $0) }, [300, 600, 900, 900])
        XCTAssertEqual(interval(.idle, failures: 5000), 900)
        XCTAssertEqual(interval(.live, failures: 3, isLowPower: true), 180)
    }

    func testWaitCountsFromTheLastRun() {
        XCTAssertEqual(SyncCadence.wait(lastRunAt: nil, now: now, interval: 45), 0)
        XCTAssertEqual(SyncCadence.wait(lastRunAt: now.addingTimeInterval(-15), now: now, interval: 45), 30)
        // Wechsel zu Planen, der letzte Lauf ist älter: sofort.
        XCTAssertEqual(SyncCadence.wait(lastRunAt: now.addingTimeInterval(-100), now: now, interval: 45), 0)
        // Uhrzeit zurückgestellt: nicht stundenlang schweigen.
        XCTAssertEqual(SyncCadence.wait(lastRunAt: now.addingTimeInterval(3600), now: now, interval: 45), 0)
    }

    // MARK: Was sichtbar ist

    func testFreshnessOfThePages() {
        func freshness(_ section: AppSection, recipes: Bool = false, sharesTasks: Bool = true, sharesRecipes: Bool = true) -> SyncFreshness {
            .of(section: section, showsRecipes: recipes, sharesTasks: sharesTasks, sharesRecipes: sharesRecipes)
        }
        XCTAssertEqual(freshness(.planning, sharesTasks: false, sharesRecipes: false), .live)
        XCTAssertEqual(freshness(.overview), .glance)
        XCTAssertEqual(freshness(.overview, sharesTasks: false), .idle)
        XCTAssertEqual(freshness(.nutrition), .idle)
        XCTAssertEqual(freshness(.nutrition, recipes: true), .glance)
        XCTAssertEqual(freshness(.nutrition, recipes: true, sharesRecipes: false), .idle)
        XCTAssertEqual(freshness(.analysis), .idle)
    }

    // MARK: Zurückkehren

    func testOnlyARealReturnComparesEverything() {
        func isReturn(background: Bool, since: Date?) -> Bool {
            SyncCadence.isReturn(wasInBackground: background, inactiveSince: since, now: now)
        }
        XCTAssertTrue(isReturn(background: true, since: now.addingTimeInterval(-2)))
        XCTAssertFalse(isReturn(background: false, since: now.addingTimeInterval(-2)), "Kontrollzentrum")
        XCTAssertFalse(isReturn(background: false, since: now.addingTimeInterval(-60)))
        XCTAssertTrue(isReturn(background: false, since: now.addingTimeInterval(-61)))
        XCTAssertTrue(isReturn(background: false, since: nil), "im Zweifel vollständig")
    }

    // MARK: Abgleichstand sichern

    func testQuietRunSavesTheStateOnlyNowAndThen() {
        var loaded = SyncState()
        XCTAssertTrue(SyncEngine.mustSave(loaded, loaded: loaded, now: now), "noch nie abgeglichen")
        loaded.lastSyncAt = now.addingTimeInterval(-60)
        XCTAssertFalse(SyncEngine.mustSave(loaded, loaded: loaded, now: now))
        XCTAssertTrue(SyncEngine.mustSave(loaded, loaded: loaded, now: now.addingTimeInterval(540)))
        XCTAssertTrue(SyncEngine.mustSave(loaded, loaded: loaded, now: now.addingTimeInterval(-3600)), "Uhrzeit zurückgestellt")
        var changed = loaded
        changed.recipesAvailable = true
        XCTAssertTrue(SyncEngine.mustSave(changed, loaded: loaded, now: now))
    }

    // MARK: Erinnerungen

    func testReminderPlanHoldsUntilSomethingCanChange() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let noon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 12)))
        let empty = ChoreReminders.PlanStamp(saves: 3, planned: [], now: noon, calendar: calendar)
        XCTAssertTrue(empty.holds(saves: 3, now: noon.addingTimeInterval(3600), calendar: calendar))
        XCTAssertFalse(empty.holds(saves: 4, now: noon.addingTimeInterval(1), calendar: calendar), "etwas gespeichert")
        XCTAssertFalse(empty.holds(saves: 3, now: noon.addingTimeInterval(12 * 3600), calendar: calendar), "neuer Tag")
        XCTAssertFalse(empty.holds(saves: 3, now: noon.addingTimeInterval(-1), calendar: calendar), "Uhrzeit zurückgestellt")

        var elsewhere = calendar
        elsewhere.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        XCTAssertFalse(empty.holds(saves: 3, now: noon.addingTimeInterval(1), calendar: elsewhere), "andere Zeitzone")

        // Nach der ersten Erinnerung kann eine weitere nachrücken.
        let planned = [ChoreReminders.Planned(taskID: UUID(), day: "2026-12-16", title: "", body: "", date: noon.addingTimeInterval(1800))]
        let stamp = ChoreReminders.PlanStamp(saves: 3, planned: planned, now: noon, calendar: calendar)
        XCTAssertTrue(stamp.holds(saves: 3, now: noon.addingTimeInterval(1799), calendar: calendar))
        XCTAssertFalse(stamp.holds(saves: 3, now: noon.addingTimeInterval(1800), calendar: calendar))
    }
}
