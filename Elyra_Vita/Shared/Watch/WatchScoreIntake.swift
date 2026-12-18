import Foundation
import SwiftData

/// Baut die Monatswertung der Haushaltspunkte für die Uhr, mit derselben
/// Rechnung wie die Karte „Dieser Monat“ auf dem iPhone (`ChoreScoreboard`).
@MainActor
enum WatchScoreIntake {
    /// Klein halten: höchstens so viele Listen und Personen je Liste.
    static let maxBoards = 3
    static let maxPeople = 6

    static func state(in context: ModelContext, now: Date = .now, calendar: Calendar = .current) -> WatchScoreState {
        let lists = (try? context.fetch(FetchDescriptor<TodoList>())) ?? []
        let completions = (try? context.fetch(FetchDescriptor<TaskCompletion>())) ?? []
        let me = ChoreNames.me
        return state(
            lists: lists,
            completions: completions,
            me: me,
            members: { ChoreScoreFormat.members(of: $0, completions: completions, me: me) },
            name: { ChoreNames.name(for: $0, me: me) },
            now: now,
            calendar: calendar
        )
    }

    /// Ohne Konto (`me` nil) oder ohne Liste mit Punkten: keine Wertung.
    /// Die zuletzt benutzte Liste (jüngste Erledigung, sonst jüngste Änderung)
    /// steht vorn; sie zeigt die Karte.
    static func state(
        lists: [TodoList],
        completions: [TaskCompletion],
        me: UUID?,
        members: (TodoList) -> [UUID],
        name: (UUID?) -> String,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> WatchScoreState {
        guard let me else { return WatchScoreState(boards: [], builtAt: now) }
        let month = ChoreScoreboard.monthKey(for: now, calendar: calendar)
        let lastUsed = Dictionary(grouping: completions, by: \.listID)
            .mapValues { $0.map(\.createdAt).max() ?? .distantPast }
        let pointLists = lists
            .filter { $0.countsPoints && !$0.isArchived }
            .sorted { left, right in
                let a = max(lastUsed[left.id] ?? .distantPast, left.updatedAt)
                let b = max(lastUsed[right.id] ?? .distantPast, right.updatedAt)
                return a != b ? a > b : left.name.localizedStandardCompare(right.name) == .orderedAscending
            }
        let boards = pointLists.prefix(maxBoards).map { list in
            let result = ChoreScoreboard.month(
                month,
                completions: completions.filter { $0.listID == list.id },
                members: members(list)
            )
            return WatchScoreBoard(
                listID: list.id,
                listName: list.name,
                month: month,
                headline: ChoreScoreFormat.headline(result, me: me, isCurrent: true),
                standings: result.standings.prefix(maxPeople).map { standing in
                    WatchScoreRow(
                        name: name(standing.userID),
                        points: standing.points,
                        rank: standing.rank,
                        isMe: standing.userID == me,
                        isLeader: standing.isWinner
                    )
                }
            )
        }
        return WatchScoreState(boards: Array(boards), builtAt: now)
    }
}
