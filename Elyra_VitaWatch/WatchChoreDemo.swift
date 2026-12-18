#if DEBUG
import Foundation

/// Beispielliste „Haushalt“ und Gewohnheiten für Bildschirmfotos im Simulator,
/// ohne iPhone. Nur mit `--demo-household-points`; in Release-Builds gibt es das nicht.
enum WatchChoreDemo {
    static let launchArgument = "--demo-household-points"

    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains(launchArgument)
    }

    static func state(now: Date = .now) -> WatchListState {
        let today = PlainDay.string(from: now)
        func day(_ offset: Int) -> String {
            PlainDay.string(from: Calendar.current.date(byAdding: .day, value: offset, to: now) ?? now)
        }
        let chores = [
            WatchChoreItem(id: UUID(), title: "Clara gassi Mittags", nextDue: today, earliest: today, points: 3, isDone: false),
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
            WatchChoreItem(id: UUID(), title: "Waschmaschine ausräumen", nextDue: WatchChoreItem.onDemandDue,
                           earliest: today, points: 2, isDone: false, lastDoneOn: today, onDemand: true,
                           lastDoneAt: now.addingTimeInterval(-12 * 60)),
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

    /// Gewohnheiten von heute: offen mit und ohne Uhrzeit, eine erledigt, ein langer Name.
    static func habitState(now: Date = .now) -> WatchHabitState {
        WatchHabitState(day: Calendar.current.startOfDay(for: now), items: [
            WatchHabitItem(id: UUID(), name: "Wiegen", isDone: false, time: "07:00",
                           symbolName: "scalemass.fill", minutes: 7 * 60),
            WatchHabitItem(id: UUID(), name: "Vitamine nehmen", isDone: true, time: "08:00",
                           symbolName: "pills.fill", minutes: 8 * 60),
            WatchHabitItem(id: UUID(), name: "Abends zehn Minuten spazieren gehen", isDone: false, time: "21:30",
                           symbolName: "figure.walk", minutes: 21 * 60 + 30),
            WatchHabitItem(id: UUID(), name: "Lesen", isDone: false, symbolName: "book.fill"),
        ])
    }

    /// Gewohnheiten von heute: offen mit und ohne Uhrzeit, eine erledigt, ein langer Name.
    static func habitState(now: Date = .now) -> WatchHabitState {
        WatchHabitState(day: Calendar.current.startOfDay(for: now), items: [
            WatchHabitItem(id: UUID(), name: "Wiegen", isDone: false, time: "07:00",
                           symbolName: "scalemass.fill", minutes: 7 * 60),
            WatchHabitItem(id: UUID(), name: "Vitamine nehmen", isDone: true, time: "08:00",
                           symbolName: "pills.fill", minutes: 8 * 60),
            WatchHabitItem(id: UUID(), name: "Abends zehn Minuten spazieren gehen", isDone: false, time: "21:30",
                           symbolName: "figure.walk", minutes: 21 * 60 + 30),
            WatchHabitItem(id: UUID(), name: "Lesen", isDone: false, symbolName: "book.fill"),
        ])
    }
}
#endif
