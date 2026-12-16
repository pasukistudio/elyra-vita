import SwiftData
import SwiftUI

// MARK: - ChoreScoreCard

/// Karte „Dieser Monat“ in einer Liste mit Punkten: alle im Haushalt mit ihren
/// Punkten, die Führenden hervorgehoben. Ein Tipp öffnet die Wertung.
struct ChoreScoreCard: View {
    @Environment(\.elyraAccentColor) private var accentColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let list: TodoList
    let completions: [TaskCompletion]
    @State private var showingScoreboard = false

    var body: some View {
        let me = ChoreNames.me
        let month = ChoreScoreboard.month(
            ChoreScoreboard.monthKey(for: .now),
            completions: completions.filter { $0.listID == list.id },
            members: ChoreScoreFormat.members(of: list, completions: completions, me: me)
        )
        Button {
            showingScoreboard = true
        } label: {
            VStack(alignment: .leading, spacing: VitaSpacing.medium) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Dieser Monat")
                            .font(.headline)
                        Text(ChoreScoreFormat.headline(month, me: me, isCurrent: true))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: VitaSpacing.small)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                if !month.standings.isEmpty {
                    scores(month, me: me)
                }
                if let prize = ChoreScoreFormat.prize(for: list, month: month.key) {
                    ChorePrizeLabel(prize: prize)
                }
            }
            .padding(.vertical, VitaSpacing.xxSmall)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Zeigt die Wertung mit früheren Monaten")
        // Das Blatt hängt an der Karte selbst: An einem Abschnitt würde es jede Zeile einzeln anbieten.
        .sheet(isPresented: $showingScoreboard) {
            ChoreScoreboardView(list: list)
                .presentationDetents([.medium, .large])
                .vitaSheetBackground()
                .presentationDragIndicator(.visible)
        }
        .task(id: list.id) {
            if HouseholdService.shared.households.isEmpty { await HouseholdService.shared.load() }
            await ChoreScoreFormat.refreshPrizes(for: list)
        }
    }

    /// Nebeneinander, solange es passt; sonst (viele Personen, große Schrift) untereinander.
    @ViewBuilder
    private func scores(_ month: ChoreScoreboard.Month, me: UUID?) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            stacked(month, me: me)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: VitaSpacing.small) {
                    ForEach(month.standings) { standing in
                        tile(standing, me: me)
                    }
                }
                stacked(month, me: me)
            }
        }
    }

    private func tile(_ standing: ChoreScoreboard.Standing, me: UUID?) -> some View {
        VStack(spacing: 2) {
            Image(systemName: "crown.fill")
                .font(.caption)
                .foregroundStyle(accentColor)
                .opacity(standing.isWinner ? 1 : 0)
                .accessibilityHidden(true)
            Text("\(standing.points)")
                .font(.title2.weight(.bold).monospacedDigit())
            Text(ChoreNames.name(for: standing.userID, me: me))
                .font(.caption)
                .foregroundStyle(standing.isWinner ? .primary : .secondary)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, VitaSpacing.small)
        .padding(.vertical, VitaSpacing.small)
        .frame(minWidth: 72, maxWidth: .infinity)
        .background(highlight(standing), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ChoreScoreFormat.spoken(standing, me: me))
    }

    private func stacked(_ month: ChoreScoreboard.Month, me: UUID?) -> some View {
        VStack(spacing: VitaSpacing.xSmall) {
            ForEach(month.standings) { standing in
                HStack(alignment: .firstTextBaseline, spacing: VitaSpacing.small) {
                    if standing.isWinner {
                        Image(systemName: "crown.fill")
                            .font(.caption)
                            .foregroundStyle(accentColor)
                            .accessibilityHidden(true)
                    }
                    Text(ChoreNames.name(for: standing.userID, me: me))
                        .fontWeight(standing.isWinner ? .semibold : .regular)
                    Spacer(minLength: VitaSpacing.small)
                    Text("\(standing.points)")
                        .font(.body.weight(.bold).monospacedDigit())
                }
                .padding(.horizontal, VitaSpacing.medium)
                .padding(.vertical, VitaSpacing.small)
                .background(highlight(standing), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ChoreScoreFormat.spoken(standing, me: me))
            }
        }
    }

    private func highlight(_ standing: ChoreScoreboard.Standing) -> Color {
        standing.isWinner ? accentColor.opacity(0.18) : Color.secondary.opacity(0.1)
    }
}

// MARK: - ChoreScoreboardView

/// Blatt „Wertung“: der laufende Monat und darunter frühere Monate.
struct ChoreScoreboardView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.elyraAccentColor) private var accentColor
    @Query private var completions: [TaskCompletion]
    @State private var editingPrize = false

    let list: TodoList

    var body: some View {
        let me = ChoreNames.me
        let months = ChoreScoreboard.months(
            completions: completions.filter { $0.listID == list.id },
            members: ChoreScoreFormat.members(of: list, completions: completions, me: me)
        )
        NavigationStack {
            List {
                ForEach(Array(months.enumerated()), id: \.element.id) { index, month in
                    Section {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ChoreScoreFormat.headline(month, me: me, isCurrent: index == 0))
                                    .font(.headline)
                                if let prize = ChoreScoreFormat.prize(for: list, month: month.key) {
                                    Text("Preis: \(prize)")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        } icon: {
                            Image(systemName: month.winners.isEmpty ? "hourglass" : "trophy.fill")
                                .foregroundStyle(accentColor)
                        }
                        ForEach(month.standings) { standing in
                            row(standing, me: me)
                        }
                        if index == 0, ChoreScoreFormat.canEditPrize(for: list) {
                            Button {
                                editingPrize = true
                            } label: {
                                Label(
                                    ChoreScoreFormat.prize(for: list, month: month.key) == nil ? "Preis festlegen" : "Preis ändern",
                                    systemImage: "gift"
                                )
                            }
                        }
                    } header: {
                        Text(index == 0
                            ? "Dieser Monat · \(ChoreScoreFormat.title(month.key))"
                            : ChoreScoreFormat.title(month.key))
                    }
                }
                Section {
                } footer: {
                    Text(ChorePrizes.shared.isAvailable && SyncCoordinator.shared.sharedListIDs.contains(list.id)
                ? "Am 1. beginnt die Zählung neu. Bei Gleichstand gewinnen alle mit den meisten Punkten. Einen Preis kann jede Person im Haushalt festlegen, für diesen und den nächsten Monat."
                : "Am 1. beginnt die Zählung neu. Bei Gleichstand gewinnen alle mit den meisten Punkten.")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Wertung")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .task(id: list.id) {
                if HouseholdService.shared.households.isEmpty { await HouseholdService.shared.load() }
                await ChoreScoreFormat.refreshPrizes(for: list)
            }
            .sheet(isPresented: $editingPrize) {
                ChorePrizeEditorView(list: list)
                    .presentationDetents([.medium, .large])
                    .vitaSheetBackground()
            }
        }
    }

    private func row(_ standing: ChoreScoreboard.Standing, me: UUID?) -> some View {
        HStack(spacing: VitaSpacing.medium) {
            Text("\(standing.rank).")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(ChoreNames.name(for: standing.userID, me: me))
                    .fontWeight(standing.isWinner ? .semibold : .regular)
                Text(standing.count == 1 ? "1 Aufgabe erledigt" : "\(standing.count) Aufgaben erledigt")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: VitaSpacing.small)
            Text(ChoreFormat.points(standing.points))
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(standing.isWinner ? accentColor : Color.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Texte

@MainActor
enum ChoreScoreFormat {
    /// Mitglieder des Haushalts, zu dem die Liste gehört.
    static func members(of list: TodoList, completions: [TaskCompletion], me: UUID?) -> [UUID] {
        let household = SyncCoordinator.shared.listHouseholds[list.id]
            ?? completions.first { $0.listID == list.id }?.householdID
        return ChoreNames.memberIDs(household: household, me: me)
    }

    /// Preis des Monats, nur wenn der Server Preise kennt und die Liste geteilt ist.
    static func prize(for list: TodoList, month: String) -> String? {
        guard canShowPrizes(for: list) else { return nil }
        return ChorePrizes.shared.prize(list: list.id, month: month)
    }

    static func canShowPrizes(for list: TodoList) -> Bool {
        ChorePrizes.shared.isAvailable && SyncCoordinator.shared.sharedListIDs.contains(list.id)
    }

    static func canEditPrize(for list: TodoList) -> Bool {
        canShowPrizes(for: list) && list.countsPoints
    }

    /// Lädt die Preise, wenn die Liste in einem Haushalt liegt (ohne Konto geschieht nichts).
    static func refreshPrizes(for list: TodoList) async {
        guard SyncCoordinator.shared.sharedListIDs.contains(list.id) else { return }
        await ChorePrizes.shared.refresh(list: list.id)
    }

    /// „Dezember 2026“.
    static func title(_ monthKey: String, calendar: Calendar = .current) -> String {
        guard let date = PlainDay.date(from: monthKey + "-01", calendar: calendar) else { return monthKey }
        var style = Date.FormatStyle.dateTime.month(.wide).year().locale(VitaFormat.locale)
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    static func headline(_ month: ChoreScoreboard.Month, me: UUID?, isCurrent: Bool) -> String {
        let winners = month.winners
        guard !winners.isEmpty else {
            if isCurrent, !month.hasActivity { return "Noch keine Punkte" }
            return "Kein Sieger"
        }
        return headline(
            names: winners.map { ChoreNames.name(for: $0.userID, me: me) },
            includesMe: winners.contains { $0.userID == me },
            isCurrent: isCurrent
        )
    }

    /// „Du führst“, „Anna hat gewonnen“, „Du und Ben habt gewonnen“.
    static func headline(names: [String], includesMe: Bool, isCurrent: Bool) -> String {
        let joined = names.count > 1
            ? names.dropLast().joined(separator: ", ") + " und " + (names.last ?? "")
            : names.first ?? ""
        if names.count == 1 {
            if includesMe { return isCurrent ? "Du führst" : "Du hast gewonnen" }
            return isCurrent ? "\(joined) führt" : "\(joined) hat gewonnen"
        }
        if includesMe { return isCurrent ? "Gleichstand: \(joined) führt" : "\(joined) habt gewonnen" }
        return isCurrent ? "Gleichstand: \(joined) führen" : "\(joined) haben gewonnen"
    }

    static func spoken(_ standing: ChoreScoreboard.Standing, me: UUID?) -> String {
        let text = "\(ChoreNames.name(for: standing.userID, me: me)), \(ChoreFormat.points(standing.points))"
        return standing.isWinner ? "\(text), vorn" : text
    }
}
