@testable import Elyra_Vita
import SwiftData
import XCTest

/// Welche Liste die Seiten „Aufgaben“ und „Einkauf“ zeigen.
@MainActor
final class ListSelectionTests: XCTestCase {
    private let a = UUID(), b = UUID(), c = UUID()
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUp() async throws {
        suite = "ListSelectionTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    // MARK: - Auswahl

    func testZeigtGemerkteSonstErste() {
        func current(_ items: [UUID], _ stored: String) -> UUID? {
            ListSelection.current(items, stored: stored) { $0 }
        }
        XCTAssertEqual(current([a, b], b.uuidString), b)
        XCTAssertEqual(current([a, b], ""), a)
        XCTAssertEqual(current([a, b], c.uuidString), a)
        XCTAssertNil(current([], a.uuidString))
    }

    func testRueckfallWennDieGewaehlteVerschwindet() {
        func remembered(_ stored: String, _ lists: [UUID]) -> String {
            ListSelection.remembered(stored: stored, lists: lists)
        }
        XCTAssertEqual(remembered(b.uuidString, [a]), a.uuidString, "gelöscht, auch vor dem ersten Öffnen")
        XCTAssertEqual(remembered(b.uuidString, [c, a, b]), b.uuidString, "neue Liste stört nicht")
        XCTAssertEqual(remembered("", [a, b]), a.uuidString, "erste Auswahl wird gemerkt")
        XCTAssertEqual(remembered(b.uuidString, []), b.uuidString)
    }

    func testTeilenSchreibtAuswahlUndReihenfolgeUm() {
        defaults.set(a.uuidString, forKey: ListSelection.tasksKey)
        defaults.set(b.uuidString, forKey: ListSelection.shoppingKey)
        defaults.set(TodoListLayout.encode([b, a]), forKey: TodoListLayout.orderKey)
        ListSelection.replace(a, with: c, in: defaults)
        XCTAssertEqual(defaults.string(forKey: ListSelection.tasksKey), c.uuidString)
        XCTAssertEqual(defaults.string(forKey: ListSelection.shoppingKey), b.uuidString)
        XCTAssertEqual(TodoListLayout.storedOrder(in: defaults), [b, c])
        XCTAssertEqual(ListSelection.remembered(stored: c.uuidString, lists: [b]), c.uuidString, "Kopie kommt erst mit dem Abgleich")
        XCTAssertEqual(ListSelection.remembered(stored: c.uuidString, lists: [c, b]), c.uuidString)
        XCTAssertEqual(ListSelection.remembered(stored: c.uuidString, lists: [b]), b.uuidString, "da gewesen und gelöscht")
    }

    // MARK: - Mitteilungen

    func testMitteilungWaehltDieListeDerAufgabe() throws {
        let context = ModelContext(try TestStore.inMemory())
        let home = TodoList(name: "Haushalt"), work = TodoList(name: "Arbeit")
        home.countsPoints = true
        let laundry = TodoTask(listID: home.id, title: "Wäsche"), report = TodoTask(listID: work.id, title: "Bericht")
        [home, work].forEach(context.insert)
        [laundry, report].forEach(context.insert)
        try context.save()
        defaults.set(work.id.uuidString, forKey: ListSelection.tasksKey)

        NotificationTarget(section: .tasks, tasks: [report.id]).selectList(in: context, defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: ListSelection.tasksKey), work.id.uuidString)
        NotificationTarget(section: .tasks, tasks: [laundry.id]).selectList(in: context, defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: ListSelection.tasksKey), home.id.uuidString)

        // Aufgabe noch nicht angekommen: die Liste mit Punkten.
        defaults.set(work.id.uuidString, forKey: ListSelection.tasksKey)
        NotificationTarget(section: .tasks, tasks: [UUID()]).selectList(in: context, defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: ListSelection.tasksKey), home.id.uuidString)
        // Gewohnheiten ändern nichts.
        XCTAssertEqual(
            NotificationTarget(section: .habits).selectList(in: context, defaults: defaults), home.id.uuidString
        )
    }

    func testMitteilungWaehltDieGeteilteEinkaufsliste() {
        let mine = ShoppingList(name: "Meine"), week = ShoppingList(name: "Woche"), party = ShoppingList(name: "Feier")
        let home = UUID()
        let old = ShoppingListItem(listID: week.id, name: "Milch"), new = ShoppingListItem(listID: party.id, name: "Eis")
        old.createdAt = Date(timeIntervalSince1970: 100)
        new.createdAt = Date(timeIntervalSince1970: 200)
        func target(_ shared: [UUID: UUID], _ items: [ShoppingListItem], household: UUID?) -> UUID? {
            NotificationTarget.shoppingList(
                for: household, lists: [mine, week, party], items: items, sharedWith: shared, current: mine.id
            )
        }
        XCTAssertEqual(target([week.id: home], [new], household: home), week.id, "einzige geteilte")
        XCTAssertEqual(target([week.id: home, party.id: home], [old, new], household: home), party.id)
        new.update(isCompleted: true)
        XCTAssertEqual(target([week.id: home, party.id: home], [old, new], household: home), week.id)
        XCTAssertNil(target([week.id: home], [old], household: UUID()))
        XCTAssertNil(target([week.id: home], [old], household: nil))
    }

    /// Kaltstart: Welche Listen geteilt sind, ist erst nach dem Abgleich bekannt.
    func testUnbekannterHaushaltMerktDieGezeigteListe() throws {
        let context = ModelContext(try TestStore.inMemory())
        let week = ShoppingList(name: "Woche"), older = ShoppingList(name: "Drogerie")
        older.createdAt = week.createdAt.addingTimeInterval(-60)
        [week, older].forEach(context.insert)
        try context.save()
        func select(_ stored: String) -> String {
            defaults.set(stored, forKey: ListSelection.shoppingKey)
            return NotificationTarget(section: .shopping, household: UUID()).selectList(in: context, defaults: defaults)
        }
        XCTAssertEqual(select(""), week.id.uuidString)
        XCTAssertEqual(defaults.string(forKey: ListSelection.shoppingKey), week.id.uuidString)
        XCTAssertEqual(select(UUID().uuidString), week.id.uuidString)
        XCTAssertEqual(select(older.id.uuidString), older.id.uuidString)
    }

    // MARK: - Texte der Seiten

    func testKopfDesEinkaufs() {
        XCTAssertEqual(ShoppingListGroups.headline(inCart: 3, total: 11), "3 von 11 im Wagen")
        XCTAssertEqual(ShoppingListGroups.headline(inCart: 2, total: 2), "Alles im Wagen")
        XCTAssertEqual(ShoppingListGroups.headline(inCart: 0, total: 0), "Die Liste ist leer")
    }

    func testAbgehaktesBleibtKurzStehen() {
        let milk = ShoppingListItem(listID: a, name: "Milch")
        milk.update(isCompleted: true)
        let staying = ShoppingListGroups(items: [milk], history: [], staying: [milk.id])
        XCTAssertEqual(staying.open.flatMap(\.items).count, 1)
        XCTAssertTrue(staying.completed.isEmpty)
        XCTAssertEqual(ShoppingListGroups(items: [milk], history: []).completed.count, 1)
    }

    func testPunktestandInWorten() throws {
        let me = UUID(), other = UUID()
        func lead(_ mine: Int, _ theirs: Int) -> String {
            func done(_ user: UUID, _ points: Int) -> TaskCompletion {
                let completion = TaskCompletion(householdID: UUID(), listID: UUID(), taskID: UUID())
                completion.userID = user
                completion.points = points
                completion.doneOn = "2026-12-10"
                return completion
            }
            let completions = [(me, mine), (other, theirs)].filter { $0.1 > 0 }.map { done($0.0, $0.1) }
            return ChoreScoreFormat.lead(
                ChoreScoreboard.month("2026-12", completions: completions, members: [me, other]), me: me
            )
        }
        XCTAssertEqual(lead(5, 2), "Du führst mit 3 Punkten")
        XCTAssertEqual(lead(3, 2), "Du führst mit 1 Punkt")
        XCTAssertEqual(lead(4, 4), "Gleichstand")
        XCTAssertEqual(lead(0, 0), "Noch keine Punkte")

        func outlook(_ points: Int, _ day: Int) throws -> String {
            let date = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 20)))
            return ChoreScoreFormat.outlook(openPoints: points, now: date)
        }
        XCTAssertEqual(try outlook(9, 30), "Heute noch 9 Punkte, der Monat endet morgen.")
        XCTAssertEqual(try outlook(1, 31), "Heute noch 1 Punkt, der Monat endet heute.")
        XCTAssertEqual(try outlook(2, 28), "Heute noch 2 Punkte, Monatsende in 3 Tagen.")
        XCTAssertEqual(try outlook(0, 10), "Heute ist nichts mehr zu holen.")
    }

    func testTexteUnterEinerAufgabe() throws {
        let now = try XCTUnwrap(PlainDay.date(from: "2026-12-16")).addingTimeInterval(12 * 3600)
        func status(_ day: String?) -> TodoTaskStatus {
            TodoTaskStatus(
                task: TodoTask(listID: a, title: "x", dueDate: day.flatMap { PlainDay.date(from: $0) }), chore: nil, now: now
            )
        }
        XCTAssertEqual(status("2026-12-15").text, "Seit gestern dran")
        XCTAssertTrue(status("2026-12-15").isWaiting)
        XCTAssertNil(status("2026-12-16").text, "steht schon unter „Heute“")
        XCTAssertEqual(status("2026-12-17").text, "Morgen")
        XCTAssertFalse(status("2026-12-17").isWaiting)
        XCTAssertNil(status(nil).text)
    }

    func testSymboleZuAufgaben() {
        XCTAssertEqual(TaskSymbol.name(for: "Bad putzen"), "shower.fill")
        XCTAssertEqual(TaskSymbol.name(for: "Badminton spielen"), TaskSymbol.fallback)
        XCTAssertEqual(TaskSymbol.name(for: "Müll rausbringen"), "trash.fill")
        XCTAssertEqual(TaskSymbol.name(for: "Auto waschen"), "car.fill")
        XCTAssertEqual(TaskSymbol.name(for: "Fenster waschen"), "sparkles")
        XCTAssertEqual(TaskSymbol.name(for: "Handtücher wechseln"), "tshirt.fill")
        for title in ["Spülmaschine", "Wäsche", "Kühlschrank", "Bett", "Staubsaugen", "Rasen", "Küche", "Lampe", "Paket",
                      "Auto", "Hund", "Anruf", "Termin", "Rechnung", "Regal anbringen", "Fenster", "Einkauf"] {
            let symbol = TaskSymbol.name(for: title)
            XCTAssertNotEqual(symbol, TaskSymbol.fallback, title)
            XCTAssertNotNil(UIImage(systemName: symbol), symbol)
        }
    }
}
