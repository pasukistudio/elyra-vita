@testable import Elyra_Vita
import Foundation
import XCTest

@MainActor
final class TodayCardLayoutTests: XCTestCase {
    func testStandardShowsAllCardsInDefaultOrder() {
        let layout = TodayCardLayout(data: Data())
        XCTAssertEqual(layout, .standard)
        XCTAssertEqual(layout.visibleCards, TodayCard.allCases)
    }

    func testMoveChangesOrderAndSurvivesSaving() {
        var layout = TodayCardLayout.standard
        // Gewicht (Index 3) ganz nach oben.
        layout.move(fromOffsets: IndexSet(integer: 3), toOffset: 0)
        XCTAssertEqual(layout.order, [.weight, .calories, .water, .habits, .tasks, .health])

        let restored = TodayCardLayout(data: layout.data)
        XCTAssertEqual(restored.order, layout.order)
        XCTAssertFalse(restored.isStandard)
    }

    func testHidingRemovesCardFromVisibleButKeepsItsPlace() {
        var layout = TodayCardLayout.standard
        layout.setVisible(false, for: .water)
        layout.setVisible(false, for: .health)
        XCTAssertEqual(layout.visibleCards, [.calories, .habits, .weight, .tasks])
        XCTAssertEqual(layout.order, TodayCard.allCases)

        let restored = TodayCardLayout(data: layout.data)
        XCTAssertFalse(restored.isVisible(.water))
        XCTAssertFalse(restored.isVisible(.health))

        layout.setVisible(true, for: .water)
        XCTAssertTrue(layout.isVisible(.water))
    }

    func testAllHiddenGivesEmptyList() {
        var layout = TodayCardLayout.standard
        TodayCard.allCases.forEach { layout.setVisible(false, for: $0) }
        XCTAssertTrue(layout.visibleCards.isEmpty)
    }

    func testResetRestoresStandard() {
        var layout = TodayCardLayout.standard
        layout.move(fromOffsets: IndexSet(integer: 0), toOffset: 6)
        layout.setVisible(false, for: .tasks)
        layout.reset()
        XCTAssertEqual(layout, .standard)
        XCTAssertTrue(layout.isStandard)
    }

    func testUnknownIdsAreDroppedAndMissingCardsInsertedAtDefaultPlace() throws {
        // Gespeichert von einer anderen Version: unbekannte Karte „steps“,
        // doppelt „water“, es fehlen „habits“ und „tasks“.
        let json = #"{"order":["health","steps","water","calories","water","weight"],"hidden":["steps","weight"]}"#
        let layout = TodayCardLayout(data: try XCTUnwrap(json.data(using: .utf8)))

        XCTAssertEqual(Set(layout.order), Set(TodayCard.allCases))
        XCTAssertEqual(layout.order.count, TodayCard.allCases.count)
        // „habits“ folgt im Standard auf „water“, „tasks“ auf „weight“.
        XCTAssertEqual(layout.order, [.health, .water, .habits, .calories, .weight, .tasks])
        XCTAssertEqual(layout.hidden, [.weight])
    }

    func testBrokenDataFallsBackToStandard() {
        let layout = TodayCardLayout(data: Data("kaputt".utf8))
        XCTAssertEqual(layout, .standard)
    }

    func testMissingFirstCardIsInsertedAtTop() throws {
        let json = #"{"order":["health","water"],"hidden":[]}"#
        let layout = TodayCardLayout(data: try XCTUnwrap(json.data(using: .utf8)))
        XCTAssertEqual(layout.order.first, .calories)
        XCTAssertEqual(layout.order, [.calories, .health, .water, .habits, .weight, .tasks])
    }
}

@MainActor
final class TodayAgendaTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "de_DE")
        calendar.firstWeekday = 2
        calendar.timeZone = .current
        return calendar
    }

    private func day(_ dayOfMonth: Int, hour: Int = 12) throws -> Date {
        // Montag, 7. Dezember 2026.
        try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: dayOfMonth, hour: hour)))
    }

    // MARK: Gewohnheiten

    func testOnlyDueHabitsAreShown() throws {
        let monday = try day(7)
        let tuesday = try day(8)
        let anchor = try day(1)

        let daily = Habit(name: "Dehnen", anchorDate: anchor)
        let mondays = Habit(name: "Wochenplan", recurrence: .selectedDays, anchorDate: anchor)
        mondays.selectedWeekdaysMask = 1 << (calendar.component(.weekday, from: monday) - 1)
        let archived = Habit(name: "Alt", anchorDate: anchor)
        archived.isArchived = true
        let future = Habit(name: "Später", anchorDate: try day(20))

        let habits = [daily, mondays, archived, future]
        XCTAssertEqual(
            Set(TodayAgenda.dueHabits(habits, completions: [], on: monday, calendar: calendar).map(\.name)),
            ["Dehnen", "Wochenplan"]
        )
        XCTAssertEqual(
            TodayAgenda.dueHabits(habits, completions: [], on: tuesday, calendar: calendar).map(\.name),
            ["Dehnen"]
        )
    }

    func testWeeklyHabitStaysVisibleOnTheDayItWasDone() throws {
        let monday = try day(7)
        let tuesday = try day(8)
        let weekly = Habit(name: "Laufen", recurrence: .weekly, anchorDate: try day(1))
        let completion = HabitCompletion(habitID: weekly.id, day: monday)

        // Am Tag des Abhakens bleibt sie (abgehakt) stehen …
        XCTAssertEqual(
            TodayAgenda.dueHabits([weekly], completions: [completion], on: monday, calendar: calendar).count, 1
        )
        // … am nächsten Tag ist das Wochenziel erfüllt und sie fällt weg.
        XCTAssertTrue(
            TodayAgenda.dueHabits([weekly], completions: [completion], on: tuesday, calendar: calendar).isEmpty
        )
    }

    // MARK: Aufgaben

    func testDueTasksFromAllListsIncludingOverdue() throws {
        let today = try day(10)
        let first = TodoList(name: "Persönlich")
        let second = TodoList(name: "Haushalt")
        let archived = TodoList(name: "Archiv")
        archived.isArchived = true

        let dueToday = TodoTask(listID: first.id, title: "Zahnarzt", dueDate: try day(10, hour: 9))
        let overdue = TodoTask(listID: second.id, title: "Müll", dueDate: try day(8))
        let tomorrow = TodoTask(listID: first.id, title: "Paket", dueDate: try day(11))
        let noDate = TodoTask(listID: first.id, title: "Irgendwann")
        let inArchive = TodoTask(listID: archived.id, title: "Alt", dueDate: try day(9))

        let result = TodayAgenda.dueTasks(
            [dueToday, overdue, tomorrow, noDate, inArchive],
            lists: [first, second, archived],
            on: today,
            calendar: calendar
        )
        XCTAssertEqual(result.map(\.title), ["Müll", "Zahnarzt"])
        XCTAssertTrue(TodayAgenda.isOverdue(overdue, on: today, calendar: calendar))
        XCTAssertFalse(TodayAgenda.isOverdue(dueToday, on: today, calendar: calendar))
    }

    func testTaskDoneTodayStaysAtTheEnd() throws {
        let list = TodoList(name: "Persönlich")
        let open = TodoTask(listID: list.id, title: "Offen", dueDate: .now)
        let done = TodoTask(listID: list.id, title: "Erledigt", dueDate: .now)
        done.update(isCompleted: true)
        let doneEarlier = TodoTask(listID: list.id, title: "Gestern erledigt", dueDate: .now)
        doneEarlier.update(isCompleted: true)
        doneEarlier.completedAt = Calendar.current.date(byAdding: .day, value: -1, to: .now)

        let result = TodayAgenda.dueTasks([done, open, doneEarlier], lists: [list], on: .now)
        XCTAssertEqual(result.map(\.title), ["Offen", "Erledigt"])
    }
}
