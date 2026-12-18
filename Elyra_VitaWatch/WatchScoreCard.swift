import SwiftUI

// MARK: - Karte auf der Startseite

/// Zeile „Haushaltspunkte“ auf der Startseite: „42 : 38“ und „Du führst“.
/// Ohne Liste mit Punkten gibt es keine Zeile. Ein Tipp öffnet die Wertung.
struct WatchScoreCardRow: View {
    @Environment(WatchWeightStore.self) private var store

    var body: some View {
        let status = store.score.status()
        if status != .empty {
            NavigationLink {
                WatchScoreView()
            } label: {
                WatchScoreCard(status: status)
            }
            .watchCard()
        }
    }
}

/// Inhalt der Karte, im Aufbau wie die übrigen Karten der Startseite.
struct WatchScoreCard: View {
    let status: WatchScoreFormat.Status

    var body: some View {
        HStack(spacing: 8) {
            WatchIconTile(systemImage: "crown.fill", color: isLeading ? Color.accentColor : VitaPalette.tasks)
            VStack(alignment: .leading, spacing: 0) {
                Text(WatchScoreFormat.title(board))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                value
                if let note {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(WatchScoreFormat.spokenCard(status))
        .accessibilityHint("Zeigt die Wertung")
    }

    private var board: WatchScoreBoard? {
        switch status {
        case .current(let board), .newMonth(let board): board
        case .notLoaded, .empty: nil
        }
    }

    private var isLeading: Bool {
        if case .current(let board) = status { return WatchScoreFormat.me(board)?.isLeader == true }
        return false
    }

    @ViewBuilder
    private var value: some View {
        switch status {
        case .current(let board):
            let lines = WatchScoreFormat.valueLines(board)
            // Bei großer Schrift zwei Zeilen statt abgeschnittener Zahlen.
            ViewThatFits(in: .horizontal) {
                valueText(WatchScoreFormat.value(board))
                if !lines.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(lines, id: \.self) { valueText($0) }
                    }
                }
            }
        case .newMonth:
            valueText("Neuer Monat")
        case .notLoaded, .empty:
            valueText("Noch nicht geladen")
        }
    }

    private var note: String? {
        switch status {
        case .current(let board): board.headline
        // Die Zahlen des Vormonats nicht als aktuell zeigen.
        case .newMonth: "Noch keine Punkte"
        case .notLoaded, .empty: nil
        }
    }

    private func valueText(_ text: String) -> some View {
        Text(text)
            .font(.headline.monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }
}

// MARK: - Wertung

/// Kleine Wertung: eine Zeile je Person, darunter weitere Listen mit Punkten.
/// Keine früheren Monate; die stehen auf dem iPhone.
struct WatchScoreView: View {
    @Environment(WatchWeightStore.self) private var store

    var body: some View {
        let state = store.score.state
        let status = store.score.status()
        List {
            switch status {
            case .notLoaded:
                message("Noch nicht geladen", detail: "Öffne Elyra Vita auf dem iPhone.")
            case .empty:
                message("Keine Liste mit Punkten", detail: "Punkte gibt es in geteilten Listen.")
            case .newMonth:
                message("Neuer Monat", detail: "Am 1. beginnt die Zählung neu. Der Stand kommt vom iPhone.")
            case .current:
                ForEach(state?.boards ?? []) { board in
                    Section {
                        ForEach(Array(board.standings.enumerated()), id: \.offset) { _, row in
                            scoreRow(row)
                        }
                    } header: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(board.listName)
                            Text(board.headline)
                                .textCase(nil)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            NavigationLink {
                ListsView(kind: .todo)
            } label: {
                Label("Aufgaben öffnen", systemImage: "checklist")
            }
            .watchCard()
            if let state, WatchScoreFormat.isStale(state) {
                Text(WatchStand.text(state.builtAt))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("Punkte")
    }

    private func scoreRow(_ row: WatchScoreRow) -> some View {
        HStack(spacing: 6) {
            Text("\(row.rank).")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(row.name)
                .fontWeight(row.isLeader ? .semibold : .regular)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if row.isLeader {
                Image(systemName: "crown.fill")
                    .font(.caption2)
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 4)
            Text("\(row.points)")
                .font(.headline.monospacedDigit())
                .foregroundStyle(row.isLeader ? Color.accentColor : .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .watchCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(WatchScoreFormat.spokenRow(row))
    }

    private func message(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline)
            Text(detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .watchCard()
        .accessibilityElement(children: .combine)
    }
}
