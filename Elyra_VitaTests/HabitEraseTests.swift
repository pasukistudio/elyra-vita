#if DEBUG
import Supabase
import SwiftData
import XCTest
@testable import Elyra_Vita

/// Gewohnheiten vom Server löschen (#27, Schritt 6): Auf jedem Gerät bleibt,
/// was dort liegt, und nichts davon geht ungefragt wieder hoch.
@MainActor
final class HabitEraseTests: XCTestCase {
    private let user = UUID()

    // MARK: Helfer

    private func makeDevice(_ server: FakeSyncBackend) throws -> Device {
        let device = try Device(backend: server, user: user)
        device.syncsHabits = true
        return device
    }

    @discardableResult
    private func makeHabit(_ name: String = "Lesen", doneDaysAgo: [Int] = [], on device: Device) throws -> Habit {
        let habit = Habit(name: name)
        device.context.insert(habit)
        for offset in doneDaysAgo { check(habit.id, daysAgo: offset, on: device) }
        try device.context.save()
        return habit
    }

    private func check(_ habitID: UUID, daysAgo: Int, on device: Device) {
        let today = Calendar.current.startOfDay(for: .now)
        let day = Calendar.current.date(byAdding: .day, value: -daysAgo, to: today) ?? today
        device.context.insert(HabitCompletion(habitID: habitID, day: day))
    }

    private func habits(on device: Device) throws -> [Habit] {
        try device.context.fetch(FetchDescriptor<Habit>(sortBy: [SortDescriptor(\.name)]))
    }

    private func completions(on device: Device) throws -> Int {
        try device.context.fetchCount(FetchDescriptor<HabitCompletion>())
    }

    private func state(of device: Device) -> SyncState {
        SyncStateStore(user: device.user, directory: device.stateDirectory).load()
    }

    private func choice(on device: Device) -> HabitSyncConsent.Choice {
        HabitSyncConsent.choice(for: device.user, in: device.defaults)
    }

    /// Zwei Geräte mit derselben Gewohnheit und zwei Haken.
    private func makePair(_ server: FakeSyncBackend) async throws -> (first: Device, second: Device, habit: UUID) {
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let habit = try makeHabit(doneDaysAgo: [0, 1], on: first)
        try await first.sync()
        try await second.sync()
        XCTAssertEqual(try completions(on: second), 2)
        return (first, second, habit.id)
    }

    private func assertNothingOnServer(_ server: FakeSyncBackend, line: UInt = #line) {
        XCTAssertFalse(server.hasHabitRows(user), line: line)
    }

    // MARK: Löschen

    func testErasingKeepsEverythingOnBothDevicesAndEndsTheSync() async throws {
        let server = FakeSyncBackend()
        let (first, second, habit) = try await makePair(server)
        try await first.habitServer.erase()
        assertNothingOnServer(server)
        XCTAssertEqual(choice(on: first), .off)

        // Das zweite Gerät weiß noch nichts und hat Neues: Listen gehen weiter.
        check(habit, daysAgo: 2, on: second)
        second.context.insert(ShoppingList(name: "Einkauf"))
        try second.context.save()
        let report = try await second.sync()
        XCTAssertEqual(report.uploaded, 1)
        XCTAssertEqual(server.liveIDs(.shoppingLists).count, 1)
        XCTAssertEqual(choice(on: second), .erasedElsewhere)

        try await first.sync()
        for (device, days) in [(first, 2), (second, 3)] {
            let quiet = try await device.sync()
            XCTAssertEqual(quiet, SyncReport())
            XCTAssertEqual(try habits(on: device).map(\.id), [habit])
            XCTAssertEqual(try completions(on: device), days)
            XCTAssertFalse(state(of: device).fingerprints.keys.contains { $0.hasPrefix("habit") })
        }
        assertNothingOnServer(server)
    }

    func testErasingDuringAnUploadLetsNothingBackAndHouseholdsContinue() async throws {
        let server = FakeSyncBackend()
        let (_, second, habit) = try await makePair(server)
        let household = UUID()
        server.addMember(user, to: household)
        let list = ShoppingList(name: "Gemeinsam")
        second.context.insert(list)
        try second.context.save()
        try await second.sync()
        server.shareShoppingList(list.id, owner: user, into: household)
        try await second.sync()

        check(habit, daysAgo: 2, on: second)
        let shared = try XCTUnwrap(second.lists().first)
        second.context.insert(ShoppingListItem(listID: shared.id, name: "Milch"))
        try second.context.save()
        // Der Lauf hat die Nummer schon geprüft, dann löscht das andere Gerät
        // und schaltet gleich wieder ein.
        server.beforeHabitUpsertOnce = { [user] in
            server.eraseHabits(user)
            server.enableHabits(user)
        }
        try await second.sync()

        assertNothingOnServer(server)
        XCTAssertEqual(server.householdLiveIDs(.shoppingItems, household: household).count, 1)
        XCTAssertEqual(choice(on: second), .erasedElsewhere)
        XCTAssertEqual(try habits(on: second).count, 1)
        XCTAssertEqual(try completions(on: second), 3)
        let quiet = try await second.sync()
        XCTAssertEqual(quiet, SyncReport())
    }

    func testOldDeviceDeletesNothingAfterSwitchingOnAgain() async throws {
        let server = FakeSyncBackend()
        let (first, second, habit) = try await makePair(server)
        try await first.habitServer.erase()
        try await first.habitServer.enable()
        try await first.sync()
        XCTAssertEqual(server.liveIDs(.habits), [SyncFormat.key(habit)])
        XCTAssertEqual(server.liveIDs(.habitCompletions).count, 2)

        // Hat hier inzwischen gelöscht, mit der alten Zustimmung.
        try SyncLocalStore.delete(ids: [SyncFormat.key(habit)], from: .habits, in: second.context)
        try second.context.save()
        try await second.sync()
        XCTAssertEqual(server.liveIDs(.habits).count, 1)
        XCTAssertEqual(server.liveIDs(.habitCompletions).count, 2)
        XCTAssertEqual(choice(on: second), .erasedElsewhere)

        // Der Server lehnt auch einen Lauf ab, der die Prüfung schon hinter sich hat.
        do {
            try await server.backend(for: user).markDeleted([SyncFormat.key(habit)], in: .habits, habitEpoch: 1)
            XCTFail("Veraltete Nummer angenommen")
        } catch SyncError.habitsErased {}
    }

    func testLostAnswerCountsAsErased() async throws {
        let server = FakeSyncBackend()
        let (first, _, _) = try await makePair(server)
        server.loseEraseAnswerOnce = true
        try await first.habitServer.erase()
        assertNothingOnServer(server)
        XCTAssertNil(state(of: first).habitsEpoch)
    }

    func testFailedEraseStopsTheSyncAndCanBeRepeated() async throws {
        let server = FakeSyncBackend()
        let (first, _, habit) = try await makePair(server)
        server.habitSyncOffline = true
        do {
            try await first.habitServer.erase()
            XCTFail("Ohne Netz gelöscht")
        } catch is FakeSyncBackend.Offline {}
        XCTAssertTrue(server.hasHabitRows(user))
        XCTAssertEqual(choice(on: first), .off)

        server.habitSyncOffline = false
        check(habit, daysAgo: 2, on: first)
        try first.context.save()
        let report = try await first.sync()
        XCTAssertEqual(report, SyncReport(), "aus heißt aus")
        try await first.habitServer.erase()
        assertNothingOnServer(server)
        XCTAssertEqual(try completions(on: first), 3)
    }

    // MARK: Einschalten

    func testSwitchingOnWithoutConnectionStaysOff() async throws {
        let server = FakeSyncBackend()
        let first = try makeDevice(server)
        server.habitSyncOffline = true
        do {
            try await first.habitServer.enable()
            XCTFail("Ohne Netz eingeschaltet")
        } catch is FakeSyncBackend.Offline {}
        XCTAssertEqual(choice(on: first), .off)
    }

    func testSwitchingOnAgainBringsBothDevicesTogetherWithoutDuplicates() async throws {
        let server = FakeSyncBackend()
        let (first, second, habit) = try await makePair(server)
        try await first.habitServer.erase()
        check(habit, daysAgo: 2, on: first)
        try first.context.save()
        check(habit, daysAgo: 3, on: second)
        try second.context.save()
        try await second.sync()

        try await first.habitServer.enable()
        XCTAssertEqual(choice(on: first), .on(epoch: 2))
        try await first.sync()
        try await second.habitServer.enable()
        try await second.sync()
        try await first.sync()

        for device in [first, second] {
            XCTAssertEqual(try habits(on: device).map(\.id), [habit])
            XCTAssertEqual(try completions(on: device), 4)
            let quiet = try await device.sync()
            XCTAssertEqual(quiet, SyncReport())
        }
        XCTAssertEqual(server.liveIDs(.habitCompletions).count, 4)
    }

    func testOldRunDoesNotSwitchOffANewConsent() throws {
        let device = try makeDevice(FakeSyncBackend())
        HabitSyncConsent.set(.on(epoch: 2), for: user, in: device.defaults)
        HabitSyncConsent.markErased(epoch: 1, for: user, in: device.defaults)
        XCTAssertEqual(choice(on: device), .on(epoch: 2))
        HabitSyncConsent.set(.off, for: user, in: device.defaults)
        HabitSyncConsent.markErased(epoch: 2, for: user, in: device.defaults)
        XCTAssertEqual(choice(on: device), .off)
    }

    func testConsentWithoutNumberIsAskedAgain() throws {
        let device = try makeDevice(FakeSyncBackend())
        device.defaults.set("on", forKey: "habitSync.choice.\(SyncFormat.key(user))")
        XCTAssertEqual(choice(on: device), .undecided)
    }

    // MARK: Abmelden

    func testSignOutKeepsHabitsTheServerNoLongerHas() async throws {
        let server = FakeSyncBackend()
        let (first, second, _) = try await makePair(server)
        let known = state(of: second)
        var allowed = await second.habitServer.serverStillHasHabits(known: known)
        XCTAssertTrue(allowed)

        server.habitSyncOffline = true
        allowed = await second.habitServer.serverStillHasHabits(known: known)
        XCTAssertFalse(allowed, "ohne Netz ist es offen")
        server.habitSyncOffline = false

        // Gelöscht, danach wieder eingeschaltet: Der Server hat nur, was das erste Gerät hat.
        try await first.habitServer.erase()
        allowed = await second.habitServer.serverStillHasHabits(known: known)
        XCTAssertFalse(allowed)
        try await first.habitServer.enable()
        allowed = await second.habitServer.serverStillHasHabits(known: known)
        XCTAssertFalse(allowed)
        try await second.habitServer.enable()
        allowed = await second.habitServer.serverStillHasHabits(known: known)
        XCTAssertFalse(allowed, "neu zugestimmt, aber noch nicht abgeglichen")
    }

    /// Abmelden mit „Von diesem Gerät löschen“, wie `SyncCoordinator.prepareSignOut`.
    private func signOutRemovingData(_ device: Device) async throws {
        var known = state(of: device)
        known.habitsEnabled = await device.habitServer.serverStillHasHabits(known: known)
        try device.habitServer.rememberOwner(known: known, keepingLocalData: false, in: device.context)
        try SyncLocalStore.removeSyncedHabits(known: known, in: device.context)
        try SyncLocalStore.removeAll(in: device.context)
        SyncStateStore(user: device.user, directory: device.stateDirectory).remove()
    }

    func testHabitsLeftBehindOfflineNeverReachAnotherAccountAndComeBackToTheirOwn() async throws {
        let server = FakeSyncBackend()
        let (first, _, habit) = try await makePair(server)
        let fresh = try makeHabit("Neu ohne Netz", on: first)
        server.habitSyncOffline = true
        try await signOutRemovingData(first)
        XCTAssertEqual(try habits(on: first).count, 2, "ohne Netz bleibt alles hier")
        server.habitSyncOffline = false

        let other = UUID()
        first.signIn(as: other)
        // Auch ein neuer Haken an der fremden Gewohnheit bleibt hier.
        check(habit, daysAgo: 5, on: first)
        let own = try makeHabit("Von der zweiten Person", on: first)
        let household = UUID()
        server.addMember(other, to: household)
        try await first.sync()
        let uploaded = server.owners.filter { $0.value == other && $0.key.hasPrefix("habit") }
        XCTAssertEqual(Set(uploaded.keys), ["habits/\(SyncFormat.key(own.id))"])

        first.signIn(as: user)
        try await first.sync()
        XCTAssertEqual(server.owners["habits/\(SyncFormat.key(fresh.id))"], user)
        XCTAssertEqual(server.owners["habits/\(SyncFormat.key(own.id))"], other)
        XCTAssertFalse(state(of: first).ignored.contains("habits/\(SyncFormat.key(habit))"))
    }

    func testErasedHabitsStayWithTheirAccountAfterSwitching() async throws {
        let server = FakeSyncBackend()
        let (first, second, habit) = try await makePair(server)
        try await first.habitServer.erase()
        try await second.sync()
        let other = UUID()
        for device in [first, second] {
            try await signOutRemovingData(device)
            XCTAssertEqual(try habits(on: device).map(\.id), [habit])
            device.signIn(as: other)
            try await device.sync()
        }
        XCTAssertFalse(server.hasHabitRows(other))

        // Das eigene Konto schaltet wieder ein: Sie gelten nicht als fremd.
        first.signIn(as: user)
        try await first.habitServer.enable()
        try await first.sync()
        XCTAssertEqual(server.owners["habits/\(SyncFormat.key(habit))"], user)
        XCTAssertEqual(server.liveIDs(.habitCompletions).count, 2)
    }

    /// Abmelden mit „Behalten“.
    private func signOutKeepingData(_ device: Device) throws {
        try device.habitServer.rememberOwner(known: state(of: device), keepingLocalData: true, in: device.context)
    }

    func testHabitCreatedRightAfterSwitchingBelongsToTheNewAccount() async throws {
        let server = FakeSyncBackend()
        let (first, _, habit) = try await makePair(server)
        try signOutKeepingData(first)
        let other = UUID()
        first.signIn(as: other)
        // Noch vor dem ersten Abgleich des neuen Kontos.
        let own = try makeHabit("Neu", doneDaysAgo: [0], on: first)
        try await first.sync()
        XCTAssertEqual(server.owners["habits/\(SyncFormat.key(own.id))"], other)
        XCTAssertEqual(server.owners["habits/\(SyncFormat.key(habit))"], user)

        try signOutKeepingData(first)
        first.signIn(as: user)
        try await first.sync()
        XCTAssertTrue(state(of: first).ignored.contains("habits/\(SyncFormat.key(own.id))"))
        XCTAssertEqual(server.owners["habits/\(SyncFormat.key(own.id))"], other)
    }

    func testSigningOutBeforeTheFirstRunClaimsNothingOfOthers() async throws {
        let server = FakeSyncBackend()
        let (first, _, _) = try await makePair(server)
        try signOutKeepingData(first)
        let other = UUID()
        first.signIn(as: other)
        let own = try makeHabit("Neu", on: first)
        try await first.sync()
        try signOutKeepingData(first)

        // Zurück und ohne einen einzigen Abgleich gleich wieder abgemeldet.
        first.signIn(as: user)
        try await signOutRemovingData(first)
        first.signIn(as: user)
        try await first.sync()
        XCTAssertEqual(server.owners["habits/\(SyncFormat.key(own.id))"], other)
        XCTAssertTrue(state(of: first).ignored.contains("habits/\(SyncFormat.key(own.id))"))
    }

    func testUnsentHabitKeepsItsAccountAfterErasingElsewhere() async throws {
        let server = FakeSyncBackend()
        let (first, second, _) = try await makePair(server)
        let unsent = try makeHabit("Ohne Netz angelegt", on: second)
        try await first.habitServer.erase()
        try await second.sync()
        try await signOutRemovingData(second)
        let other = UUID()
        second.signIn(as: other)
        try await second.sync()
        XCTAssertFalse(server.hasHabitRows(other))
        XCTAssertTrue(try habits(on: second).contains { $0.id == unsent.id })
    }

    func testCompletionsAreFreeAgainAfterTheAccountInBetweenIsDeleted() async throws {
        let server = FakeSyncBackend()
        let (first, _, habit) = try await makePair(server)
        try await first.habitServer.erase()
        try signOutKeepingData(first)
        let other = UUID()
        first.signIn(as: other)
        // Wie Entwicklungsstände, die den Besitzer noch nicht festhielten: alles gilt als fremd.
        let store = SyncStateStore(user: other, directory: first.stateDirectory)
        try store.saveForeign(Set(SyncLocalStore.rows(of: .habitCompletions, in: first.context).keys
                .map { SyncState.key(.habitCompletions, $0) }).union([SyncState.key(.habits, SyncFormat.key(habit))]))
        try await first.sync()
        // Wie `AccountService.forgetAccount`.
        try store.saveForeign(store.load().ignored)
        try store.updateHabitOwners { $0.forget(other) }
        store.remove()

        first.signIn(as: user)
        try await first.habitServer.enable()
        try await first.sync()
        XCTAssertEqual(server.liveIDs(.habits), [SyncFormat.key(habit)])
        XCTAssertEqual(server.liveIDs(.habitCompletions).count, 2)
    }

    func testSwitchingWithoutProperSignOutStaysCautious() async throws {
        let server = FakeSyncBackend()
        let (first, _, _) = try await makePair(server)
        // Sitzung abgelaufen, anderes Konto: Es steht nicht fest, wem was gehört.
        let unsent = try makeHabit("Von wem?", on: first)
        let other = UUID()
        first.signIn(as: other)
        try await first.sync()
        XCTAssertFalse(server.hasHabitRows(other))
        first.signIn(as: user)
        try await first.sync()
        // Könnte auch von der anderen Person sein: bleibt hier, geht in kein Konto.
        XCTAssertNil(server.owners["habits/\(SyncFormat.key(unsent.id))"])
        XCTAssertTrue(try habits(on: first).contains { $0.id == unsent.id })
    }

    func testUnclearHabitsStayUnclearForAThirdAccount() async throws {
        let server = FakeSyncBackend()
        let (first, _, habit) = try await makePair(server)
        let unsent = try makeHabit("Von wem?", on: first)
        // Erste Sitzung ohne Abmelden beendet, die zweite ordentlich.
        let second = UUID()
        first.signIn(as: second)
        try await first.sync()
        try signOutKeepingData(first)

        let third = UUID()
        first.signIn(as: third)
        try await first.sync()
        XCTAssertFalse(server.hasHabitRows(third))
        XCTAssertNil(server.owners["habits/\(SyncFormat.key(unsent.id))"])
        XCTAssertEqual(server.owners["habits/\(SyncFormat.key(habit))"], user)
        XCTAssertEqual(try habits(on: first).count, 2)
    }

    // MARK: Vor dem Löschen

    func testSuccessfulRunWithOutdatedConsentDoesNotCountAsSynced() async throws {
        let server = FakeSyncBackend()
        let (first, second, habit) = try await makePair(server)
        XCTAssertTrue(second.habitServer.hasSynced(epoch: 1))
        try await first.habitServer.erase()
        try await first.habitServer.enable()
        check(habit, daysAgo: 3, on: first)
        try first.context.save()
        try await first.sync()
        XCTAssertTrue(first.habitServer.hasSynced(epoch: 2))

        try await second.sync()
        XCTAssertFalse(second.habitServer.hasSynced(epoch: 1), "die neuen Haken sind hier nicht angekommen")
        XCTAssertEqual(try completions(on: second), 2)
    }

    func testRemovalAfterErasingElsewhereFailsSilentlyAndEndsNextTime() async throws {
        let server = FakeSyncBackend()
        // Auf dem Server liegt nichts mehr, also lehnt er die Löschung nicht ab.
        try await server.backend(for: user).markDeleted([SyncFormat.key(UUID())], in: .habits, habitEpoch: 1)
        let (first, second, _) = try await makePair(server)
        try await first.habitServer.erase()
        try await second.sync()
        XCTAssertEqual(choice(on: second), .erasedElsewhere)
        XCTAssertEqual(try habits(on: second).count, 1)
    }

    func testServerCodeBecomesOwnError() throws {
        func decoded(_ code: String) throws -> Error {
            try JSONDecoder().decode(
                PostgrestError.self, from: Data(#"{"code":"\#(code)","message":"habit sync is off or outdated"}"#.utf8)
            )
        }
        guard case SyncError.habitsErased = SupabaseSyncBackend.translated(try decoded("VH001")) else {
            return XCTFail("VH001 nicht erkannt")
        }
        XCTAssertTrue(SupabaseSyncBackend.translated(try decoded("42501")) is PostgrestError)
    }

    func testAvailabilityFromAnOlderProbeIsAskedAgain() throws {
        let old = try JSONDecoder().decode(SyncState.self, from: Data(#"{"habitsAvailable":true,"cursor":4}"#.utf8))
        XCTAssertFalse(old.habitsAvailable)
        XCTAssertEqual(old.cursor, 4)
        var current = SyncState()
        current.habitsAvailable = true
        let reloaded = try JSONDecoder().decode(SyncState.self, from: JSONEncoder().encode(current))
        XCTAssertEqual(reloaded, current)
    }

    func testForgettingKeepsListsAndRowsOfOtherAccounts() {
        var state = SyncState()
        state.fingerprints = ["habits/a": "1", "habit_completions/b": "2", "todo_tasks/c": "3"]
        state.parents = ["habit_completions/b": "a", "todo_tasks/c": "l"]
        state.ignored = ["habits/x"]
        state.keptLocal = [SyncKeptLocal.key(scope: SyncState.personalScope, table: .habits, reason: .limit): 2,
                           SyncKeptLocal.key(scope: SyncState.personalScope, table: .recipes, reason: .limit): 1]
        state.setCursor(7, of: .habits, household: nil)
        state.setCursor(9, of: .recipes, household: nil)
        state.cursor = 5
        state.habitsMerged = true
        state.habitsEpoch = 1
        state.forgetHabits()
        XCTAssertEqual(state.fingerprints, ["todo_tasks/c": "3"])
        XCTAssertEqual(state.parents, ["todo_tasks/c": "l"])
        XCTAssertEqual(state.ignored, ["habits/x"])
        XCTAssertEqual(state.keptLocal.count, 1)
        XCTAssertEqual(state.cursor(of: .habits, household: nil), 0)
        XCTAssertEqual(state.cursor(of: .recipes, household: nil), 9)
        XCTAssertEqual(state.cursor, 5)
        XCTAssertFalse(state.habitsMerged)
        XCTAssertNil(state.habitsEpoch)
    }
}
#endif
