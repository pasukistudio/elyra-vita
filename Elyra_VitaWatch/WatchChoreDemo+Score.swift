#if DEBUG
import Foundation

extension WatchChoreDemo {
    /// Wertung zu den Beispieldaten: zwei Personen, ich vorn.
    static func scoreState(now: Date = .now) -> WatchScoreState {
        WatchScoreState(
            boards: [
                WatchScoreBoard(
                    listID: UUID(), listName: "Haushalt",
                    month: WatchScoreFormat.monthKey(for: now),
                    headline: "Du führst",
                    standings: [
                        WatchScoreRow(name: "Du", points: 42, rank: 1, isMe: true, isLeader: true),
                        WatchScoreRow(name: "Partner", points: 38, rank: 2, isMe: false, isLeader: false),
                    ]
                ),
            ],
            builtAt: now.addingTimeInterval(-5 * 60)
        )
    }
}
#endif
