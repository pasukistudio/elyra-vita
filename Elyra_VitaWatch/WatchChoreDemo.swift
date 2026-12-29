#if DEBUG
import SwiftUI

/// Beispieldaten für alle Seiten, für Bildschirmfotos im Simulator ohne iPhone.
/// Nur mit `--demo-household-points`; in Release-Builds gibt es das nicht.
/// Dazu wahlweise: `--demo-not-loaded` (noch kein Stand vom iPhone),
/// `--demo-page <gewohnheiten>` (Seite wie bei den Komplikationen),
/// `--demo-large-text` (größte Schrift der Uhr), `--demo-small` (Ausschnitt wie 40 mm).
enum WatchChoreDemo {
    static let launchArgument = "--demo-household-points"

    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains(launchArgument)
    }

    static var isNotLoaded: Bool {
        ProcessInfo.processInfo.arguments.contains("--demo-not-loaded")
    }

    /// Seite, die gleich nach dem Start offen ist.
    static var page: WatchRoute? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "--demo-page"), index + 1 < arguments.count else { return nil }
        return WatchRoute(rawValue: arguments[index + 1])
    }

    static var textSize: DynamicTypeSize? {
        ProcessInfo.processInfo.arguments.contains("--demo-large-text") ? .accessibility3 : nil
    }

    /// Ausschnitt so groß wie die kleinste Uhr (40 mm), um Umbrüche grob zu prüfen.
    static var isSmall: Bool {
        ProcessInfo.processInfo.arguments.contains("--demo-small")
    }

    static func waterState(now: Date = .now) -> WatchWaterState {
        WatchWaterState(
            totalMilliliters: 750, day: Calendar.current.startOfDay(for: now),
            favorites: [150, 250, 330, 500], goalMilliliters: 2500
        )
    }

    static func weightState(now: Date = .now) -> WatchWeightState {
        WatchWeightState(kilograms: 72.4, date: Calendar.current.date(byAdding: .day, value: -1, to: now))
    }

    static func state(now: Date = .now) -> WatchListState {
        let today = PlainDay.string(from: now)
        func day(_ offset: Int) -> String {
            PlainDay.string(from: Calendar.current.date(byAdding: .day, value: offset, to: now) ?? now)
        }
        let chores = [
            WatchChoreItem(id: UUID(), title: "Mit dem Hund raus", nextDue: today, earliest: today, points: 3, isDone: false),
            WatchChoreItem(id: UUID(), title: "Handtücher wechseln", nextDue: day(-1), earliest: day(-1), points: 1, isDone: false),
            WatchChoreItem(id: UUID(), title: "Staubsaugen", nextDue: day(3), earliest: today, points: 2, isDone: false,
                           progress: "1 von 2 diese Woche", period: "week"),
            WatchChoreItem(id: UUID(), title: "Kühlschrank auswischen", nextDue: day(14), earliest: today, points: 3,
                           isDone: false, progress: "0 von 1 diesen Monat", period: "month"),
            WatchChoreItem(id: UUID(), title: "Müll rausbringen", nextDue: day(3), earliest: day(2), points: 2,
                           isDone: false, lastDoneOn: today),
            WatchChoreItem(id: UUID(), title: "Bad putzen", nextDue: day(4), earliest: day(4), points: 4, isDone: false),
            WatchChoreItem(id: UUID(), title: "Spülmaschine ausräumen", nextDue: WatchChoreItem.onDemandDue,
                           earliest: today, points: 1, isDone: false, onDemand: true),
            // Heute zweimal: der eigene Haken lässt sich zurücknehmen, der fremde nicht.
            WatchChoreItem(id: UUID(), title: "Waschmaschine ausräumen", nextDue: WatchChoreItem.onDemandDue,
                           earliest: today, points: 2, isDone: false, lastDoneOn: today, onDemand: true,
                           lastDoneAt: now.addingTimeInterval(-12 * 60), todayTicks: [
                               WatchChoreTick(id: UUID(), at: now.addingTimeInterval(-12 * 60), name: "Du", points: 2, canUndo: true),
                               WatchChoreTick(id: UUID(), at: now.addingTimeInterval(-3 * 3600), name: "Partner", points: 2, canUndo: false),
                           ]),
            WatchChoreItem(id: UUID(), title: "Schreibtisch aufbauen", nextDue: WatchChoreItem.onDemandDue,
                           earliest: today, points: 5, isDone: false, once: true),
            WatchChoreItem(id: UUID(), title: "Regal anbringen", nextDue: day(3), earliest: today, points: 3,
                           isDone: false, once: true),
        ]
        let list = WatchListGroup(
            id: UUID(), name: "Haushalt",
            items: [
                WatchListItem(id: UUID(), title: "Glühbirne kaufen", detail: "E27, warmweiß", isDone: false),
                WatchListItem(id: UUID(), title: "Fenster putzen", detail: nil, isDone: true),
            ],
            chores: chores
        )
        let shopping = WatchListGroup(id: UUID(), name: "Wocheneinkauf", items: [
            WatchListItem(id: UUID(), title: "Milch", detail: "2 l", isDone: false),
            WatchListItem(id: UUID(), title: "Haferflocken", detail: nil, isDone: false),
            WatchListItem(id: UUID(), title: "Äpfel", detail: "1 kg", isDone: true),
        ])
        // Zwei Einkaufslisten: Die Uhr zeigt erst die Auswahl.
        let drugstore = WatchListGroup(id: UUID(), name: "Drogerie", items: [
            WatchListItem(id: UUID(), title: "Zahnpasta", detail: nil, isDone: false),
        ])
        return WatchListState(shopping: [shopping, drugstore], todos: [list])
    }

    /// Gewohnheiten von heute: eine jetzt dran, offen mit und ohne Uhrzeit, eine erledigt, ein langer Name.
    static func habitState(now: Date = .now) -> WatchHabitState {
        let due = max(0, HabitAgenda.minuteOfDay(now) - 20)
        return WatchHabitState(day: Calendar.current.startOfDay(for: now), items: [
            WatchHabitItem(id: UUID(), name: "Wiegen", isDone: false, time: HabitAgenda.clockText(minutes: due),
                           symbolName: "scalemass.fill", minutes: due),
            WatchHabitItem(id: UUID(), name: "Vitamine nehmen", isDone: true, time: "08:00",
                           symbolName: "pills.fill", colorName: "orange", minutes: 8 * 60),
            WatchHabitItem(id: UUID(), name: "Abends zehn Minuten spazieren gehen", isDone: false, time: "21:30",
                           symbolName: "figure.walk", minutes: 21 * 60 + 30),
            WatchHabitItem(id: UUID(), name: "Lesen", isDone: false, symbolName: "book.fill", colorName: "blue"),
        ])
    }
}
#endif
