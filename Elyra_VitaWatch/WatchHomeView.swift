import SwiftUI

/// Startseite der Uhr: Karten im Stil des iPhones, Wasser und Gewohnheiten zuerst.
struct WatchHomeView: View {
    @Environment(WatchWeightStore.self) private var store
    @Environment(WatchNavigation.self) private var navigation
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var navigation = navigation
        NavigationStack(path: $navigation.path) {
            List {
                NavigationLink(value: WatchRoute.water) {
                    waterCard
                }
                .watchCard()
                NavigationLink(value: WatchRoute.habits) {
                    habitsCard
                }
                .watchCard()
                NavigationLink(value: WatchRoute.shopping) {
                    card(
                        title: "Einkauf",
                        value: listValue(.shopping),
                        systemImage: "cart.fill",
                        tone: .shopping
                    )
                }
                .watchCard()
                NavigationLink(value: WatchRoute.todos) {
                    tasksCard
                }
                .watchCard()
                NavigationLink(value: WatchRoute.weight) {
                    card(title: "Gewicht", value: weightValue, systemImage: "scalemass.fill", tone: .weight)
                }
                .watchCard()
                WatchStandLabel()
            }
            // Neu aufgebaut bei der Rückkehr zur Startseite: wieder ganz oben.
            .id(navigation.homeGeneration)
            .navigationTitle("Elyra Vita")
            .navigationDestination(for: WatchRoute.self) { route in
                switch route {
                case .water: WaterEntryView()
                case .habits: HabitsListView()
                case .shopping: ListsView(kind: .shopping)
                case .todos: ListsView(kind: .todo)
                case .weight: WeightEntryView()
                }
            }
        }
        .listNotice()
        // Antippen einer Komplikation.
        .onOpenURL { url in
            guard let route = WatchRoute(url: url) else { return }
            navigation.open(route)
        }
        // Eingabeseiten: beim Verlassen zurück zur Startseite.
        .onChange(of: scenePhase) { _, phase in
            navigation.scenePhaseChanged(to: phase)
        }
    }

    // MARK: - Wasser

    private var waterCard: some View {
        let water = store.water
        let total = water.todayMilliliters
        let goal = water.goalMilliliters
        let amount = "\(VitaFormat.number(total)) ml"
        return card(
            title: "Wasser",
            // Ohne Stand vom iPhone kein „0 ml“, als wäre nichts getrunken.
            value: water.state == nil && total == 0
                ? .missing("Noch nicht geladen")
                : goal.map {
                    CardValue(text: amount, detail: "von \(VitaFormat.number($0))")
                } ?? CardValue(text: amount, detail: "heute"),
            systemImage: "drop.fill",
            tone: .water,
            bar: goal.flatMap { goal in
                goal > 0
                    ? WatchSegmentBar(segments: 10, filled: min(10, Double(total) / Double(goal) * 10), tone: .water)
                    : nil
            }
        )
    }

    // MARK: - Gewohnheiten

    private var habitsCard: some View {
        let habits = store.habits
        let showsBar = !habits.isStale && !habits.items.isEmpty
        return card(
            title: "Gewohnheiten", value: habitsValue, systemImage: "repeat", tone: .habits,
            bar: showsBar
                ? WatchSegmentBar(segments: habits.items.count, filled: Double(habits.doneCount), tone: .done)
                : nil
        )
    }

    private var habitsValue: CardValue {
        let habits = store.habits
        if habits.isStale { return .missing("Noch nicht geladen") }
        let done = habits.doneCount, total = habits.items.count
        guard done < total else { return CardValue(text: HabitsListView.headline(done: done, total: total)) }
        return CardValue(text: "\(done) von \(total)", detail: "geschafft", detailIsOptional: true)
    }

    // MARK: - Listen und Gewicht

    private var tasksCard: some View {
        let overdue = store.lists.overdueCount
        return card(
            title: "Aufgaben",
            value: listValue(.todo),
            systemImage: "checklist",
            tone: .tasks,
            overdue: overdue > 0 ? "\(overdue) überfällig" : nil
        )
    }

    /// Ohne Stand vom iPhone kein „0 offen“, das wie „alles erledigt“ aussähe.
    private func listValue(_ kind: WatchListKind) -> CardValue {
        guard store.lists.state != nil else { return .missing("Noch nicht geladen") }
        return CardValue(text: "\(store.lists.openCount(kind)) offen")
    }

    private var weightValue: CardValue {
        guard let kilograms = store.state.kilograms else { return .missing("Noch kein Wert") }
        return CardValue(text: VitaFormat.kilograms(kilograms))
    }

    // MARK: - Bausteine

    /// Was auf einer Karte zählt.
    private struct CardValue {
        var text: String
        /// Klein daneben, wenn es eng wird darunter.
        var detail: String?
        /// Entfällt, statt eine eigene Zeile zu brauchen.
        var detailIsOptional = false
        /// Noch kein Wert: klein statt kräftig.
        var isMissing = false

        static func missing(_ text: String) -> CardValue { CardValue(text: text, isMissing: true) }
    }

    /// Das Symbol nennt den Bereich, deshalb steht der Name klein und der Wert groß.
    private func card(
        title: String,
        value: CardValue,
        systemImage: String,
        tone: VitaTone,
        bar: WatchSegmentBar? = nil,
        overdue: String? = nil
    ) -> some View {
        HStack(spacing: 10) {
            WatchSymbolField(systemImage: systemImage, tone: tone)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.footnote)
                    .foregroundStyle(VitaPalette.quietText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                valueLine(value)
                bar?.padding(.top, 6).padding(.bottom, 3)
                if let overdue {
                    WatchOverdueText(text: overdue)
                        .font(.footnote)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func valueLine(_ value: CardValue) -> some View {
        let text = Text(value.text)
            .font(value.isMissing ? .footnote : .headline.monospacedDigit())
        let detail = value.detail.map {
            Text($0)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(VitaPalette.quietText)
                .lineLimit(1)
        }
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                text.lineLimit(1)
                detail
            }
            VStack(alignment: .leading, spacing: 0) {
                text.lineLimit(2)
                if !value.detailIsOptional { detail }
            }
            .minimumScaleFactor(0.7)
        }
    }
}
