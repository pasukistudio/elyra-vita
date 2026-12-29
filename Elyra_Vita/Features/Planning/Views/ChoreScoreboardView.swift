import SwiftData
import SwiftUI

// MARK: - ChoreScoreCard

/// Kopfkarte einer Liste mit Punkten: zu zweit als Tauziehen, mit mehr
/// Personen als Reihe je Person, dazu wer führt, was heute noch zu holen ist
/// und worum es geht. „Frühere Monate“ öffnet die Wertung.
struct ChoreScoreCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .largeTitle) private var numberSize = 42.0

    let list: TodoList
    let completions: [TaskCompletion]
    /// Punkte, die heute noch zu holen sind.
    let openPoints: Int
    let onInvite: () -> Void
    @State private var showingScoreboard = false

    var body: some View {
        let me = ChoreNames.me
        let members = ChoreScoreFormat.members(of: list, completions: completions, me: me)
        let month = ChoreScoreboard.month(
            ChoreScoreboard.monthKey(for: .now),
            completions: completions.filter { $0.listID == list.id },
            members: members
        )
        VitaHeaderCard(tone: .tasks) {
            VStack(alignment: .leading, spacing: 0) {
                header(month)
                if month.standings.count == 2, let mine = month.standings.first(where: { $0.userID == me }),
                   let other = month.standings.first(where: { $0.userID != me }) {
                    duel(mine, other, me: me, members: members)
                } else if !month.standings.isEmpty {
                    rows(month, me: me, members: members)
                }
                Text(ChoreScoreFormat.lead(month, me: me))
                    .font(.title3.bold())
                    .contentTransition(.numericText())
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, VitaSpacing.small)
                if isAlone(month) {
                    Text("Lade jemanden ein, dann vergleicht ihr eure Punkte.")
                        .font(.subheadline)
                        .foregroundStyle(VitaPalette.quietText)
                        .padding(.top, 2)
                    Button("Einladen", action: onInvite)
                        .buttonStyle(.vitaTone(.tasks))
                        .padding(.top, VitaSpacing.small)
                } else {
                    Text(ChoreScoreFormat.outlook(openPoints: openPoints))
                        .font(.subheadline)
                        .foregroundStyle(VitaPalette.quietText)
                        .contentTransition(.numericText())
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
                if let prize = ChoreScoreFormat.prize(for: list, month: month.key) {
                    ChorePrizeLabel(prize: prize).padding(.top, VitaSpacing.small)
                }
            }
            .animation(.snappy, value: month)
            // Das Blatt hängt an der Karte selbst: An einem Abschnitt würde es jede Zeile einzeln anbieten.
            .sheet(isPresented: $showingScoreboard) {
                ChoreScoreboardView(list: list)
                    .vitaSheet([.medium, .large])
            }
            .task(id: list.id) {
                if HouseholdService.shared.households.isEmpty { await HouseholdService.shared.load() }
                await ChoreScoreFormat.refreshPrizes(for: list)
            }
        }
    }

    /// Nur ich, und das steht fest: Ohne geladenen Haushalt wüsste man es nicht.
    private func isAlone(_ month: ChoreScoreboard.Month) -> Bool {
        month.standings.count < 2 && !HouseholdService.shared.households.isEmpty
    }

    private func header(_ month: ChoreScoreboard.Month) -> some View {
        let title = Text("Punkte im \(ChoreScoreFormat.monthName(month.key))")
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
        let button = Button {
            showingScoreboard = true
        } label: {
            HStack(spacing: 5) {
                Text("Frühere Monate")
                VitaChevron(color: VitaTone.tasks.text)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(VitaTone.tasks.text)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Öffnet die Wertung mit Preis")
        .accessibilityIdentifier("tasks.scoreboard")
        return ViewThatFits(in: .horizontal) {
            HStack {
                title.fixedSize()
                Spacer(minLength: VitaSpacing.small)
                button.fixedSize()
            }
            VStack(alignment: .leading, spacing: 0) {
                title.fixedSize(horizontal: false, vertical: true).padding(.top, VitaSpacing.medium)
                button
            }
        }
        .padding(.top, -12)
    }

    // MARK: Zu zweit

    @ViewBuilder
    private func duel(
        _ mine: ChoreScoreboard.Standing, _ other: ChoreScoreboard.Standing, me: UUID?, members: [UUID]
    ) -> some View {
        let otherTone = VitaPersonColor.tone(for: other.userID, me: me, members: members)
        HStack(spacing: VitaSpacing.small) {
            side(mine, tone: .petrol, isTrailing: false, me: me)
            Spacer(minLength: 0)
            side(other, tone: otherTone, isTrailing: true, me: me)
        }
        // Ohne feste Höhe staucht die Listenzeile die beiden großen Zahlen.
        .fixedSize(horizontal: false, vertical: true)
        VitaTugOfWar(
            mine: mine.points, theirs: other.points, otherName: ChoreNames.name(for: other.userID, me: me),
            otherTone: otherTone ?? .berry, track: VitaPalette.card
        )
        // Wer führt, steht gleich darunter als Text.
        .accessibilityHidden(true)
        .padding(.top, VitaSpacing.small)
    }

    private func side(
        _ standing: ChoreScoreboard.Standing, tone: VitaTone?, isTrailing: Bool, me: UUID?
    ) -> some View {
        let name = ChoreNames.name(for: standing.userID, me: me)
        // Der Platz gehört der Zahl, der Kreis wächst kaum mit.
        let badge = VitaPersonBadge(name: name, tone: tone, size: dynamicTypeSize.isAccessibilitySize ? 36 : 54)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
        return HStack(spacing: VitaSpacing.medium) {
            if !isTrailing { badge }
            VStack(alignment: isTrailing ? .trailing : .leading, spacing: -2) {
                Text(name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("\(standing.points)")
                    .font(.system(size: numberSize, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
            }
            .foregroundStyle(tone?.text ?? VitaPalette.quietText)
            if isTrailing { badge }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ChoreScoreFormat.spoken(standing, me: me))
    }

    // MARK: Allein oder zu mehreren

    private func rows(_ month: ChoreScoreboard.Month, me: UUID?, members: [UUID]) -> some View {
        VStack(spacing: VitaSpacing.small) {
            ForEach(month.standings) { standing in
                let name = ChoreNames.name(for: standing.userID, me: me)
                let tone = VitaPersonColor.tone(for: standing.userID, me: me, members: members)
                HStack(spacing: VitaSpacing.medium) {
                    VitaPersonBadge(name: name, tone: tone, size: 32)
                    Text(name)
                        .fontWeight(standing.isWinner ? .semibold : .regular)
                    if standing.isWinner {
                        Image(systemName: "crown.fill")
                            .font(.footnote)
                            .foregroundStyle(VitaTone.amber.text)
                    }
                    Spacer(minLength: VitaSpacing.small)
                    Text("\(standing.points)")
                        .font(.title2.bold().monospacedDigit())
                        .foregroundStyle(tone?.text ?? VitaPalette.quietText)
                        .contentTransition(.numericText())
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ChoreScoreFormat.spoken(standing, me: me))
            }
        }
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

    /// „Dezember“.
    static func monthName(_ monthKey: String, calendar: Calendar = .current) -> String {
        title(monthKey, calendar: calendar).components(separatedBy: " ").first ?? monthKey
    }

    /// Stand im laufenden Monat mit Vorsprung: „Du führst mit 3 Punkten“.
    static func lead(_ month: ChoreScoreboard.Month, me: UUID?) -> String {
        let text = headline(month, me: me, isCurrent: true)
        guard month.winners.count == 1, let first = month.winners.first, month.standings.count > 1 else {
            // Zu zweit reicht das Wort, die Namen stehen darüber.
            return month.winners.count == 2 && month.standings.count == 2 ? "Gleichstand" : text
        }
        let second = month.standings.filter { $0.id != first.id }.map(\.points).max() ?? 0
        let lead = first.points - second
        return lead > 0 ? "\(text) mit \(lead == 1 ? "1 Punkt" : "\(lead) Punkten")" : text
    }

    /// „Heute noch 9 Punkte, der Monat endet morgen.“
    static func outlook(openPoints: Int, now: Date = .now, calendar: Calendar = .current) -> String {
        let today = openPoints > 0 ? "Heute noch \(ChoreFormat.points(openPoints))" : "Heute ist nichts mehr zu holen"
        guard let end = calendar.dateInterval(of: .month, for: now)?.end,
              let left = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: end).day,
              left <= 7 else { return today + "." }
        switch left {
        case 1: return "\(today), der Monat endet heute."
        case 2: return "\(today), der Monat endet morgen."
        default: return "\(today), Monatsende in \(left - 1) Tagen."
        }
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
