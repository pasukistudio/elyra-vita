#if DEBUG
import SwiftData
import XCTest
@testable import Elyra_Vita

/// Symbol und Farbe einer Aufgabe: Anzeige, Auswahl und Abgleich, auch mit
/// älteren App-Ständen und einem Server ohne die Spalten.
@MainActor
final class TaskStyleTests: XCTestCase {
    private let anna = UUID()
    private let ben = UUID()

    // MARK: Anzeige

    func testEmptyMeansAutomatic() {
        let task = TodoTask(listID: UUID(), title: "Müll rausbringen")
        XCTAssertEqual(task.displaySymbol, "trash.fill")
        XCTAssertNil(task.displayColor)
        task.update(symbolName: "house.fill", colorName: "teal")
        XCTAssertEqual(task.displaySymbol, "house.fill")
        XCTAssertEqual(task.displayColor, HabitColor.teal.color)
        // Ändern ohne Angabe lässt die Wahl stehen.
        task.update(title: "Bad putzen", isCompleted: true)
        XCTAssertEqual(task.displaySymbol, "house.fill")
        XCTAssertEqual(task.colorName, "teal")
        task.update(symbolName: "", colorName: "")
        XCTAssertEqual(task.displaySymbol, "shower.fill")
        XCTAssertNil(task.displayColor)
    }

    func testUnknownNamesFallBackAndStayStored() {
        let task = TodoTask(listID: UUID(), title: "Müll rausbringen")
        task.update(symbolName: "gibt.es.nicht", colorName: "neon")
        XCTAssertEqual(task.displaySymbol, "trash.fill")
        XCTAssertNil(task.displayColor)
        XCTAssertEqual(task.symbolName, "gibt.es.nicht")
        XCTAssertEqual(task.colorName, "neon")
    }

    func testPickerOffersOnlyAvailableSymbolsOnce() {
        let all = TaskAppearance.allSymbols
        XCTAssertEqual(TaskAppearance.commonSymbols.count, 18)
        XCTAssertEqual(Set(all.map(\.name)).count, all.count)
        XCTAssertEqual(Set(all.map(\.title)).count, all.count, "VoiceOver braucht verschiedene Namen")
        for item in all {
            XCTAssertTrue(HabitSymbols.isAvailable(item.name), item.name)
            XCTAssertLessThanOrEqual(item.name.count, 100)
        }
        // Volle Reihen mit sechs Symbolen.
        XCTAssertEqual(all.count % 6, 0)
        // Alles, was automatisch erscheint, lässt sich auch wählen.
        for title in ["Spülmaschine", "Auto", "Fenster", "Wäsche", "Müll", "Kühlschrank", "Bett", "Dusche", "Kleidung",
                      "Staubsaugen", "Garten", "Küche", "Lampe", "Einkauf", "Paket", "Hund", "Anruf", "Termin",
                      "Steuer", "Reparieren", "Irgendwas"] {
            let symbol = TaskSymbol.name(for: title)
            XCTAssertTrue(all.contains { $0.name == symbol }, symbol)
        }
    }

    // MARK: Abgleich

    private func serverRow(_ server: FakeSyncBackend, _ id: UUID) throws -> SyncRow {
        try XCTUnwrap(server.tables[.todoTasks]?[SyncFormat.key(id)])
    }

    private func task(on device: Device) throws -> TodoTask {
        try XCTUnwrap(device.tasks().first)
    }

    /// Zwei Geräte eines Kontos mit einer Aufgabe, beide abgeglichen.
    private func twoDevices(knowsStyle: Bool) async throws -> (FakeSyncBackend, Device, Device, TodoTask) {
        let server = FakeSyncBackend()
        server.supportsStyle = knowsStyle
        let a = try Device(backend: server, user: anna)
        let b = try Device(backend: server, user: anna)
        let list = TodoList(name: "Haushalt")
        a.context.insert(list)
        let task = TodoTask(listID: list.id, title: "Regal")
        a.context.insert(task)
        try a.context.save()
        try await a.sync()
        try await b.sync()
        return (server, a, b, task)
    }

    func testChoiceTravelsToOtherDevicesAndBack() async throws {
        let (server, a, b, mine) = try await twoDevices(knowsStyle: true)
        XCTAssertEqual(try serverRow(server, mine.id).string("symbol_name"), "")
        mine.update(symbolName: "house.fill", colorName: "teal")
        try a.context.save()
        let upload = try await a.sync()
        XCTAssertEqual(upload.uploaded, 1)
        try await b.sync()
        let theirs = try task(on: b)
        XCTAssertEqual(theirs.symbolName, "house.fill")
        XCTAssertEqual(theirs.colorName, "teal")

        // Zurück auf automatisch kommt ebenso an.
        theirs.update(symbolName: "", colorName: "")
        try b.context.save()
        try await b.sync()
        try await a.sync()
        XCTAssertEqual(mine.symbolName, "")
        XCTAssertEqual(mine.colorName, "")
        let quiet = try await b.sync()
        XCTAssertEqual(quiet, SyncReport())
    }

    /// Eine neuere App hat etwas gewählt, das es hier nicht gibt: Bearbeiten
    /// hier überschreibt es nicht.
    func testUnknownNamesSurviveAnEditHere() async throws {
        let (server, a, b, mine) = try await twoDevices(knowsStyle: true)
        mine.update(symbolName: "kuenftig.neu", colorName: "neon")
        try a.context.save()
        try await a.sync()
        try await b.sync()
        let theirs = try task(on: b)
        XCTAssertNil(theirs.displayColor)
        theirs.update(title: "Regal anbringen", isCompleted: true)
        try b.context.save()
        try await b.sync()
        let row = try serverRow(server, mine.id)
        XCTAssertEqual(row.string("title"), "Regal anbringen")
        XCTAssertEqual(row.string("symbol_name"), "kuenftig.neu")
        XCTAssertEqual(row.string("color_name"), "neon")
    }

    /// Eine ältere App lädt die Zeile ohne die Spalten hoch, beim Abhaken wie
    /// beim Bearbeiten.
    func testOlderAppKeepsTheChoice() async throws {
        let (server, a, _, mine) = try await twoDevices(knowsStyle: true)
        mine.update(symbolName: "house.fill", colorName: "teal")
        try a.context.save()
        try await a.sync()

        var old = SyncLocalStore.row(try serverRow(server, mine.id), in: .todoTasks, format: 5)
        XCTAssertNil(old["symbol_name"])
        XCTAssertNil(old["color_name"])
        for field in ["change_seq", "updated_at", "deleted_at"] { old[field] = nil }
        old["title"] = .string("Regal anbringen")
        old["is_completed"] = .bool(true)
        try await server.backend(for: anna).upsert([old], into: .todoTasks)

        let report = try await a.sync()
        XCTAssertEqual(report.uploaded, 0)
        XCTAssertEqual(mine.title, "Regal anbringen")
        XCTAssertTrue(mine.isCompleted)
        XCTAssertEqual(mine.symbolName, "house.fill")
        XCTAssertEqual(mine.colorName, "teal")
    }

    /// Server ohne die Migration: Der Abgleich läuft, die Spalten gehen nicht
    /// hin, und Änderungen der anderen nehmen die Wahl hier nicht weg.
    func testWithoutServerSupportTheChoiceStaysHere() async throws {
        let (server, a, b, mine) = try await twoDevices(knowsStyle: false)
        XCTAssertEqual(a.engine.store.load().format, 5)
        XCTAssertFalse(a.engine.store.load().includesTaskStyle)
        mine.update(symbolName: "house.fill", colorName: "teal")
        try a.context.save()
        let first = try await a.sync()
        XCTAssertEqual(first.uploaded, 0)
        mine.update(note: "Dübel")
        try a.context.save()
        let second = try await a.sync()
        XCTAssertEqual(second.uploaded, 1, "anderes geht weiter hoch")
        XCTAssertNil(try serverRow(server, mine.id)["symbol_name"])

        try await b.sync()
        try task(on: b).update(title: "Regal anbringen")
        try b.context.save()
        try await b.sync()
        try await a.sync()
        XCTAssertEqual(mine.title, "Regal anbringen")
        XCTAssertEqual(mine.symbolName, "house.fill")
        XCTAssertEqual(mine.colorName, "teal")
    }

    /// Nach der Migration: Die vorher gewählte Farbe geht hoch, inzwischen
    /// geänderte Titel der anderen bleiben, ohne Wahl geht nichts hoch.
    func testChoiceFromBeforeTheMigrationGoesUpAfterwards() async throws {
        let (server, a, b, mine) = try await twoDevices(knowsStyle: false)
        mine.update(colorName: "teal")
        try a.context.save()
        try await a.sync()
        try task(on: b).update(title: "Regal anbringen")
        try b.context.save()
        try await b.sync()

        server.supportsStyle = true
        // Auch ein stiller Lauf ohne neue Änderung hier nimmt den Umstieg wahr.
        let report = try await a.sync(localChanges: false)
        XCTAssertEqual(report.uploaded, 1)
        XCTAssertEqual(mine.title, "Regal anbringen")
        XCTAssertEqual(mine.colorName, "teal")
        let row = try serverRow(server, mine.id)
        XCTAssertEqual(row.string("title"), "Regal anbringen")
        XCTAssertEqual(row.string("color_name"), "teal")
        XCTAssertEqual(row.string("symbol_name"), "")
        let state = a.engine.store.load()
        XCTAssertEqual(state.format, SyncState.currentFormat)
        XCTAssertTrue(state.pendingStyleMerge.isEmpty)

        let other = try await b.sync()
        XCTAssertEqual(other.uploaded, 0)
        XCTAssertEqual(try task(on: b).colorName, "teal")
        let quiet = try await a.sync()
        XCTAssertEqual(quiet, SyncReport())
    }

    /// Haben beide gewählt, gilt je Feld die Wahl von hier, sonst die vom Server.
    func testChoicesFromBothSidesMeet() async throws {
        let (server, a, b, mine) = try await twoDevices(knowsStyle: false)
        mine.update(symbolName: "house.fill")
        try a.context.save()
        server.supportsStyle = true
        try await b.sync()
        try task(on: b).update(symbolName: "gift.fill", colorName: "coral")
        try b.context.save()
        try await b.sync()

        try await a.sync()
        XCTAssertEqual(mine.symbolName, "house.fill")
        XCTAssertEqual(mine.colorName, "coral")
        XCTAssertEqual(try serverRow(server, mine.id).string("symbol_name"), "house.fill")
        XCTAssertEqual(try serverRow(server, mine.id).string("color_name"), "coral")
        try await b.sync()
        XCTAssertEqual(try task(on: b).symbolName, "house.fill")
    }

    /// Vor dem Umstieg hier geändert (nur der Titel): Er geht hoch, ohne die
    /// Wahl der anderen zu leeren.
    func testPendingEditFromBeforeTheUpgradeKeepsTheServerChoice() async throws {
        let (server, a, b, mine) = try await twoDevices(knowsStyle: false)
        mine.update(title: "Regal anbringen")
        try a.context.save()
        server.supportsStyle = true
        try await b.sync()
        try task(on: b).update(symbolName: "gift.fill", colorName: "coral")
        try b.context.save()
        try await b.sync()

        let report = try await a.sync()
        XCTAssertEqual(report.uploaded, 1)
        let row = try serverRow(server, mine.id)
        XCTAssertEqual(row.string("title"), "Regal anbringen")
        XCTAssertEqual(row.string("symbol_name"), "gift.fill")
        XCTAssertEqual(row.string("color_name"), "coral")
        XCTAssertEqual(mine.symbolName, "gift.fill")
    }

    /// Bricht der Lauf mitten im Umstieg ab, geht beim nächsten nichts verloren.
    func testInterruptedUpgradeContinues() async throws {
        let (server, a, _, mine) = try await twoDevices(knowsStyle: false)
        mine.update(symbolName: "house.fill")
        try a.context.save()
        try await a.sync()
        server.supportsStyle = true
        server.failRowsOnce = .todoTasks
        do {
            try await a.sync()
            XCTFail("sollte abbrechen")
        } catch {}
        XCTAssertFalse(a.engine.store.load().pendingStyleMerge.isEmpty)
        try await a.sync(localChanges: false)
        XCTAssertEqual(mine.symbolName, "house.fill")
        XCTAssertEqual(try serverRow(server, mine.id).string("symbol_name"), "house.fill")
    }

    /// Umstieg bricht ab, bevor die Aufgaben neu geladen sind, danach wird hier
    /// nur der Titel geändert: Die Wahl des anderen Geräts bleibt.
    func testEditAfterInterruptedUpgradeKeepsTheServerChoice() async throws {
        let (server, a, b, mine) = try await twoDevices(knowsStyle: false)
        server.supportsStyle = true
        try await b.sync()
        try task(on: b).update(symbolName: "gift.fill", colorName: "coral")
        try b.context.save()
        try await b.sync()

        server.failRowsOnce = .todoTasks
        do {
            try await a.sync()
            XCTFail("sollte abbrechen")
        } catch {}
        XCTAssertEqual(a.engine.store.load().format, SyncState.currentFormat)
        mine.update(title: "Regal anbringen")
        try a.context.save()
        try await a.sync()

        let row = try serverRow(server, mine.id)
        XCTAssertEqual(row.string("title"), "Regal anbringen")
        XCTAssertEqual(row.string("symbol_name"), "gift.fill")
        XCTAssertEqual(row.string("color_name"), "coral")
        XCTAssertEqual(mine.symbolName, "gift.fill")
        XCTAssertTrue(a.engine.store.load().pendingStyleMerge.isEmpty)
    }

    /// Bricht der Umstieg erst nach den Aufgaben ab, ist die Wahl der anderen
    /// schon hier: Wer sie danach auf automatisch stellt, behält recht.
    func testResetAfterReceivedChoiceIsNotUndone() async throws {
        let (server, a, b, mine) = try await twoDevices(knowsStyle: false)
        server.supportsStyle = true
        try await b.sync()
        try task(on: b).update(symbolName: "gift.fill", colorName: "coral")
        try b.context.save()
        try await b.sync()

        server.supportsRecipes = true
        server.failRowsOnce = .recipes
        do {
            try await a.sync()
            XCTFail("sollte abbrechen")
        } catch {}
        XCTAssertEqual(mine.symbolName, "gift.fill")
        mine.update(symbolName: "", colorName: "")
        try a.context.save()
        // Inzwischen ändert das andere Gerät dieselbe Aufgabe.
        try task(on: b).update(note: "Dübel")
        try b.context.save()
        try await b.sync()
        try await a.sync()

        let row = try serverRow(server, mine.id)
        XCTAssertEqual(row.string("symbol_name"), "")
        XCTAssertEqual(row.string("color_name"), "")
        XCTAssertEqual(mine.symbolName, "")
    }

    /// Eine andere Person im Haushalt hat die neue App noch nicht: Von ihr ohne
    /// die Spalten geladene Zeilen kommen nach dem Update vollständig nach.
    func testRowsLoadedByTheOldAppCatchUpAfterTheUpdate() async throws {
        let server = FakeSyncBackend()
        let household = UUID()
        server.addMember(anna, to: household)
        server.addMember(ben, to: household)
        let b = try Device(backend: server, user: ben)
        let list = SyncFormat.value(UUID()), id = UUID()
        server.supportsStyle = false
        try await server.backend(for: anna).upsert(
            [["id": list, "household_id": SyncFormat.value(household), "name": .string("Wohnung")]], into: .todoLists)
        try await server.backend(for: anna).upsert(
            [["id": SyncFormat.value(id), "household_id": SyncFormat.value(household), "list_id": list,
              "title": .string("Müll")]], into: .todoTasks)
        try await b.sync()
        XCTAssertEqual(b.engine.store.load().format, 5)

        // Die Migration ist da, die Wahl trifft jemand, solange hier noch die alte App läuft.
        server.supportsStyle = true
        try await server.backend(for: anna).upsert(
            [["id": SyncFormat.value(id), "household_id": SyncFormat.value(household),
              "symbol_name": .string("house.fill"), "color_name": .string("teal")]], into: .todoTasks)
        let report = try await b.sync()
        XCTAssertEqual(report.uploaded, 0)
        XCTAssertEqual(try task(on: b).symbolName, "house.fill")
        XCTAssertEqual(try task(on: b).colorName, "teal")
    }
}
#endif
