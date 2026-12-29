@testable import Elyra_Vita
import Foundation
import SwiftUI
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
        // Gewicht (Index 4) ganz nach oben.
        layout.move(fromOffsets: IndexSet(integer: 4), toOffset: 0)
        XCTAssertEqual(layout.order, [.weight, .calories, .water, .habits, .tasks, .health])

        let restored = TodayCardLayout(data: layout.data)
        XCTAssertEqual(restored.order, layout.order)
        XCTAssertFalse(restored.isStandard)
    }

    func testHidingRemovesCardFromVisibleButKeepsItsPlace() {
        var layout = TodayCardLayout.standard
        layout.setVisible(false, for: .water)
        layout.setVisible(false, for: .health)
        XCTAssertEqual(layout.visibleCards, [.calories, .habits, .tasks, .weight])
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
        // „habits“ folgt im Standard auf „water“, „tasks“ auf „habits“.
        XCTAssertEqual(layout.order, [.health, .water, .habits, .tasks, .calories, .weight])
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
        XCTAssertEqual(layout.order, [.calories, .health, .water, .habits, .tasks, .weight])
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
    // MARK: Aufgaben mit Punkten

    private func chore(_ list: TodoList, _ title: String, due: String, recurrence: String = "interval") -> TodoTask {
        let task = TodoTask(listID: list.id, title: title)
        task.recurrenceRawValue = recurrence
        task.nextDue = due
        return task
    }

    /// Wiederkehrende Aufgaben führen ihre Fälligkeit in `nextDue` statt `dueDate`;
    /// sie fehlten deshalb auf Heute („Alles erledigt“, obwohl etwas dran war).
    func testChoresDueTodayAndOverdueAreShown() {
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        let overdue = chore(list, "Handtücher", due: "2026-12-15")
        let today = chore(list, "Bad putzen", due: "2026-12-17")
        let later = chore(list, "Fenster", due: "2026-12-20")
        let onDemand = chore(list, "Spülmaschine", due: "2026-12-01", recurrence: "on_demand")

        let result = TodayAgenda.dueChores(
            [later, today, overdue, onDemand], lists: [list], completions: [], today: "2026-12-17")
        XCTAssertEqual(result.map(\.task.title), ["Handtücher", "Bad putzen"])
        XCTAssertTrue(result.allSatisfy { !$0.isDone })
        XCTAssertTrue(
            TodayAgenda.dueTasks([later, today, overdue], lists: [list], on: .now).isEmpty,
            "die normale Aufgabenliste kennt sie nicht, deshalb die eigene Quelle"
        )
    }

    func testChoreDoneTodayStaysButOnDemandAndPlainListsDoNot() {
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        let plainList = TodoList(name: "Privat")
        // Der Server hat die nächste Fälligkeit nach dem Haken schon gesetzt.
        let done = chore(list, "Müll", due: "2026-12-20")
        let onDemand = chore(list, "Spülmaschine", due: "2026-12-01", recurrence: "on_demand")
        let notCounting = chore(plainList, "Blumen", due: "2026-12-17")
        func tick(_ task: TodoTask) -> TaskCompletion {
            let completion = TaskCompletion(householdID: UUID(), listID: list.id, taskID: task.id)
            completion.dueOn = "2026-12-17"
            completion.doneOn = "2026-12-17"
            return completion
        }
        let archived = TodoList(name: "Archiv")
        archived.countsPoints = true
        archived.isArchived = true
        let inArchive = chore(archived, "Alt", due: "2026-12-10")

        let result = TodayAgenda.dueChores(
            [done, onDemand, notCounting, inArchive], lists: [list, plainList, archived],
            completions: [tick(done), tick(onDemand)], today: "2026-12-17"
        )
        XCTAssertEqual(result.map(\.task.title), ["Müll"])
        XCTAssertEqual(result.first?.isDone, true)
    }
}

// MARK: - Inhalt der Karten

@MainActor
final class TodayCardContentTests: XCTestCase {
    /// Beim Abhaken springt nichts: Es gilt die Reihenfolge vom Öffnen.
    func testHabitTilesKeepTheirOrderAndLimit() {
        let habits = ["A", "B", "C", "D", "E"].map { Habit(name: $0) }
        let order = [habits[2].id, habits[0].id, UUID(), habits[1].id, habits[3].id]
        XCTAssertEqual(TodayAgenda.tiles(habits, order: order, limit: 4).map(\.name), ["C", "A", "B", "D"])
        // Ohne Grenze (frühere Tage) stehen alle da, Neues hinten.
        XCTAssertEqual(TodayAgenda.tiles(habits, order: order, limit: nil).map(\.name), ["C", "A", "B", "D", "E"])
        XCTAssertEqual(TodayAgenda.tiles(habits, order: [], limit: 2).map(\.name), ["A", "B"])
    }

    func testTasksSummaryCountsOpenOverdueAndDone() throws {
        let list = TodoList(name: "Privat")
        let other = TodoList(name: "Garten")
        let yesterday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: .now))
        let overdue = TodoTask(listID: other.id, title: "Rasen", dueDate: yesterday)
        let open = TodoTask(listID: list.id, title: "Zahnarzt", dueDate: .now)
        let done = TodoTask(listID: list.id, title: "Paket", dueDate: .now)
        done.update(isCompleted: true)
        func summary(_ tasks: [TodoTask], isToday: Bool = true) -> TodayAgenda.Tasks {
            TodayAgenda.Tasks(tasks, lists: [list, other], completions: [], on: .now, isToday: isToday)
        }

        XCTAssertEqual(summary([overdue, open, done]).title(), "2 Aufgaben offen")
        XCTAssertEqual(summary([overdue, open, done]).overdueText, "1 überfällig")
        XCTAssertNil(summary([open]).overdueText)
        XCTAssertEqual(summary([open]).title(), "1 Aufgabe offen")
        XCTAssertEqual(summary([done]).title(), "Alle Aufgaben geschafft")
        XCTAssertEqual(summary([done], isToday: false).title(), "1 Aufgabe erledigt")
        // Nichts dran ist nicht dasselbe wie geschafft.
        XCTAssertEqual(summary([]).title(), "Heute keine Aufgaben")
        XCTAssertNil(summary([]).overdueText)
    }

    private func plain(_ list: TodoList, _ title: String, days: Int?) -> TodoTask {
        TodoTask(listID: list.id, title: title, dueDate: days.flatMap {
            Calendar.current.date(byAdding: .day, value: $0, to: .now)
        })
    }

    private func chore(_ list: TodoList, _ title: String, days: Int, recurrence: String = "interval") -> TodoTask {
        let task = TodoTask(listID: list.id, title: title)
        task.recurrenceRawValue = recurrence
        task.nextDue = PlainDay.adding(days, to: PlainDay.string(from: .now))
        return task
    }

    private func pointsList() -> TodoList {
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        return list
    }

    func testRowsShowOverdueFirstAndAtMostThree() {
        let home = pointsList(), list = TodoList(name: "Privat")
        let tasks = [
            plain(list, "Heute", days: 0), chore(home, "Bad", days: 0), chore(home, "Fenster", days: -1),
            plain(list, "Paket", days: -3), chore(home, "Gleich alt", days: -3), plain(list, "Morgen", days: 1),
            plain(list, "Ohne Datum", days: nil), chore(home, "Bei Bedarf", days: -5, recurrence: "on_demand"),
        ]
        func agenda(_ tasks: [TodoTask], isToday: Bool = true) -> TodayAgenda.Tasks {
            TodayAgenda.Tasks(tasks, lists: [home, list], completions: [], on: .now, isToday: isToday)
        }
        let all = agenda(tasks)
        XCTAssertEqual(all.open.map(\.task.title), ["Gleich alt", "Paket", "Fenster", "Bad", "Heute"])
        XCTAssertEqual(all.open.map(\.isOverdue), [true, true, true, false, false])
        XCTAssertEqual(all.rows().map(\.task.title), ["Gleich alt", "Paket", "Fenster"])
        XCTAssertEqual(all.hidden(besides: all.rows()).map(\.task.title), ["Bad", "Heute"])
        // Punkte gibt es nur für heute.
        XCTAssertEqual(agenda(tasks, isToday: false).open.map(\.task.title), ["Paket", "Heute"])

        let three = agenda(Array(tasks.prefix(3)))
        XCTAssertEqual(three.rows().count, 3)
        XCTAssertTrue(three.hidden(besides: three.rows()).isEmpty)
        XCTAssertTrue(agenda([]).rows().isEmpty)
    }

    /// Abgehaktes bleibt an seinem Platz, nachgerückt wird erst beim nächsten Öffnen.
    func testRowsStayAfterCheckingOff() {
        let home = pointsList(), list = TodoList(name: "Privat")
        let window = chore(home, "Fenster", days: -2), parcel = plain(list, "Paket", days: -1)
        let tasks = [window, parcel, plain(list, "Arzt", days: 0), plain(list, "Brief", days: 0)]
        var completions: [TaskCompletion] = []
        func agenda() -> TodayAgenda.Tasks {
            TodayAgenda.Tasks(tasks, lists: [home, list], completions: completions, on: .now, isToday: true)
        }
        let shown = agenda().rows().map(\.id)
        XCTAssertEqual(agenda().rows().map(\.task.title), ["Fenster", "Paket", "Arzt"])

        parcel.update(isCompleted: true)
        let tick = TaskCompletion(householdID: UUID(), listID: home.id, taskID: window.id)
        tick.doneOn = PlainDay.string(from: .now)
        tick.dueOn = window.nextDue ?? ""
        completions = [tick]
        // Der Server setzt die nächste Runde.
        window.nextDue = PlainDay.adding(3, to: tick.doneOn)
        let rows = agenda().rows(shown: shown)
        XCTAssertEqual(rows.map(\.id), shown)
        XCTAssertEqual(rows.map(\.isDone), [true, true, false])
        XCTAssertEqual(agenda().hidden(besides: rows).map(\.task.title), ["Brief"])

        parcel.update(isCompleted: false)
        XCTAssertEqual(agenda().rows(shown: shown).map(\.isDone), [true, false, false])
        parcel.update(isCompleted: true)
        XCTAssertEqual(agenda().rows().map(\.task.title), ["Arzt", "Brief"])
    }

    /// An einem früheren Tag zählt der Haken für heute; die Zeile bleibt trotzdem stehen.
    func testRowStaysOnAnEarlierDay() throws {
        let list = TodoList(name: "Privat")
        let task = plain(list, "Paket", days: -3)
        let yesterday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: .now))
        func agenda() -> TodayAgenda.Tasks {
            TodayAgenda.Tasks([task], lists: [list], completions: [], on: yesterday, isToday: false)
        }
        XCTAssertEqual(agenda().rows().map(\.isOverdue), [true])
        task.update(isCompleted: true)
        let rows = agenda().rows(shown: [task.id])
        XCTAssertEqual(rows.map(\.isDone), [true])
        XCTAssertEqual(agenda().title(rows: rows), "1 Aufgabe erledigt")
        XCTAssertTrue(agenda().rows().isEmpty)
        XCTAssertEqual(agenda().title(), "Keine Aufgaben")
    }

    /// Andere Tage zeigen alles, auch das dort Erledigte.
    func testEarlierDayShowsEverything() throws {
        let list = TodoList(name: "Privat")
        let yesterday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: .now))
        let done = plain(list, "Erledigt", days: -1)
        done.update(isCompleted: true)
        done.completedAt = yesterday
        let tasks = [done] + (1 ... 4).map { plain(list, "Offen \($0)", days: -1) }
        let agenda = TodayAgenda.Tasks(tasks, lists: [list], completions: [], on: yesterday, isToday: false)
        XCTAssertEqual(agenda.rows().count, 5)
        XCTAssertEqual(agenda.rows().last?.task.title, "Erledigt")
        XCTAssertEqual(agenda.rows().last?.isDone, true)
        XCTAssertTrue(agenda.hidden(besides: agenda.rows()).isEmpty)
    }

    /// Gestern von jemand anderem erledigt, der Abgleich kommt erst, wenn Heute
    /// schon offen ist: Die Zeile bleibt eine mit Punkten und geht über den Server.
    func testOnceDoneYesterdayStaysAChore() {
        let home = pointsList()
        let shelf = chore(home, "Regal", days: -1, recurrence: "once")
        shelf.dueDate = Calendar.current.date(byAdding: .day, value: -1, to: .now)
        var completions: [TaskCompletion] = []
        func agenda() -> TodayAgenda.Tasks {
            TodayAgenda.Tasks([shelf], lists: [home], completions: completions, on: .now, isToday: true)
        }
        XCTAssertEqual(agenda().rows().map(\.isChore), [true])

        let tick = TaskCompletion(householdID: UUID(), listID: home.id, taskID: shelf.id)
        tick.doneOn = PlainDay.adding(-1, to: PlainDay.string(from: .now)) ?? ""
        tick.dueOn = shelf.nextDue ?? ""
        completions = [tick]
        // Erst nur der Haken, dann auch die Aufgabe vom Server.
        for isCompleted in [false, true] {
            shelf.isCompleted = isCompleted
            let rows = agenda().rows(shown: [shelf.id])
            XCTAssertEqual(rows.map(\.isDone), [true])
            XCTAssertEqual(rows.map(\.isChore), [true])
            XCTAssertEqual(agenda().title(rows: rows), "Alle Aufgaben geschafft")
        }
        XCTAssertTrue(agenda().rows().isEmpty)
    }

    /// Haushaltsaufgaben von gestern zählen als überfällig, nach dem Haken nicht mehr.
    func testOverdueChoresAreCounted() {
        let list = TodoList(name: "Haushalt")
        list.countsPoints = true
        let chore = TodoTask(listID: list.id, title: "Handtücher")
        let today = PlainDay.string(from: .now), yesterday = PlainDay.adding(-1, to: today) ?? today
        chore.updateSchedule(recurrence: .interval, weekdays: 0, intervalDays: 2, points: 1, reminderMinutes: nil, today: today)
        chore.nextDue = yesterday
        let open = TodayAgenda.Tasks([chore], lists: [list], completions: [], on: .now, isToday: true)
        XCTAssertEqual(open.title(), "1 Aufgabe offen")
        XCTAssertEqual(open.overdueText, "1 überfällig")

        let tick = TaskCompletion(householdID: UUID(), listID: list.id, taskID: chore.id)
        tick.dueOn = yesterday
        tick.doneOn = today
        let done = TodayAgenda.Tasks([chore], lists: [list], completions: [tick], on: .now, isToday: true)
        XCTAssertEqual(done.title(), "Alle Aufgaben geschafft")
        XCTAssertNil(done.overdueText)
    }

    /// Der Streifen endet heute, auch montags; ältere Tage stehen in Blöcken davor.
    func testDayStripAlwaysShowsYesterday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 9)))
        func strip(_ daysAgo: Int) throws -> [Int] {
            let selected = try XCTUnwrap(calendar.date(byAdding: .day, value: -daysAgo, to: monday))
            return DayStrip.days(showing: selected, now: monday, calendar: calendar).map { calendar.component(.day, from: $0) }
        }
        XCTAssertEqual(try strip(0), Array(22 ... 28))
        XCTAssertEqual(try strip(6), Array(22 ... 28))
        XCTAssertEqual(try strip(7), Array(15 ... 21))
    }

    func testTapOpensAListWithSomethingOpen() {
        let first = TodoList(name: "Privat"), second = TodoList(name: "Garten"), points = TodoList(name: "Haushalt")
        points.countsPoints = true
        let lists = [first, second, points]
        let ids = lists.map(\.id)
        let task = TodoTask(listID: second.id, title: "Rasen", dueDate: .now)
        let open = TodayAgenda.Tasks([task], lists: lists, completions: [], on: .now, isToday: true)
        XCTAssertEqual(open.listToOpen(ids, selected: second.id, pointsList: points.id), second.id)
        XCTAssertEqual(open.listToOpen(ids, selected: first.id, pointsList: points.id), second.id)
        let nothing = TodayAgenda.Tasks([], lists: lists, completions: [], on: .now, isToday: true)
        XCTAssertEqual(nothing.listToOpen(ids, selected: first.id, pointsList: points.id), points.id)
        XCTAssertNil(nothing.listToOpen(ids, selected: first.id, pointsList: nil))
    }

    func testScoreComesFromTheSelectedListIfItCountsPoints() {
        let plain = TodoList(name: "Privat"), first = TodoList(name: "Haushalt"), second = TodoList(name: "Büro")
        first.countsPoints = true
        second.countsPoints = true
        let lists = [plain, first, second]
        XCTAssertEqual(TodayAgenda.pointsList(lists, selected: second.id)?.id, second.id)
        XCTAssertEqual(TodayAgenda.pointsList(lists, selected: plain.id)?.id, first.id)
        XCTAssertNil(TodayAgenda.pointsList([plain], selected: plain.id))
    }

    func testShortRankingKeepsMe() {
        let users = (0 ..< 5).map { _ in UUID() }
        let standings = users.enumerated().map {
            ChoreScoreboard.Standing(userID: $1, points: 10 - $0, count: 1, rank: $0 + 1, isWinner: $0 == 0)
        }
        XCTAssertEqual(TodayAgenda.shortRanking(standings, me: users[1]).map(\.userID), Array(users[0 ..< 3]))
        XCTAssertEqual(TodayAgenda.shortRanking(standings, me: users[4]).map(\.userID), Array(users[0 ..< 3]) + [users[4]])
    }

    func testWeightChangeNamesTheSpan() throws {
        func entry(_ daysAgo: Int, _ weight: Double) throws -> WeightEntry {
            let date = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -daysAgo, to: .now))
            return WeightEntry(date: date, weightKilograms: weight)
        }
        XCTAssertNil(OverviewView.weightChange(in: [try entry(0, 80)]))
        XCTAssertEqual(OverviewView.weightChange(in: [try entry(12, 81.4), try entry(0, 80.6)]), "−0,8 kg in 12 Tagen")
        XCTAssertEqual(OverviewView.weightChange(in: [try entry(1, 80), try entry(0, 80)]), "Unverändert in 1 Tag")
    }

    func testWaterButtonsStayInOneRowUpToFive() {
        func lengths(_ amounts: [Int], _ size: DynamicTypeSize) -> [Int] {
            (1 ... 7).map { VitaWaterButtons.rowLength(count: $0, amounts: amounts, size: size) }
        }
        XCTAssertEqual(lengths([250, 500], .large), [1, 2, 3, 4, 5, 3, 4])
        // Große Schrift und lange Mengen brauchen mehr Reihen.
        XCTAssertEqual(lengths([250, 500], .xxxLarge), [1, 2, 3, 2, 3, 3, 3])
        XCTAssertEqual(VitaWaterButtons.rowLength(count: 5, amounts: [250, 1000], size: .large), 3)
        XCTAssertEqual(VitaWaterButtons.rowLength(count: 5, amounts: [250], size: .accessibility1), 1)
    }

    /// Leer heißt „nicht angegeben“, eine eingetippte 0 ist eine Angabe.
    func testMissingCaloriesAreNotZero() {
        XCTAssertTrue(AddCustomFoodView.isMissing(" "))
        XCTAssertFalse(AddCustomFoodView.isMissing("0"))
    }
}
