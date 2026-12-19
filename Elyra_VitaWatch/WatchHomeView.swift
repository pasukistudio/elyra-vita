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
                        detail: listDetail(.shopping),
                        systemImage: "cart.fill",
                        tint: VitaPalette.shopping
                    )
                }
                .watchCard()
                NavigationLink(value: WatchRoute.todos) {
                    card(
                        title: "Aufgaben",
                        detail: listDetail(.todo),
                        systemImage: "checklist",
                        tint: VitaPalette.tasks
                    )
                }
                .watchCard()
                NavigationLink(value: WatchRoute.weight) {
                    card(title: "Gewicht", detail: weightDetail, systemImage: "scalemass.fill", tint: VitaPalette.weight)
                }
                .watchCard()
                WatchStandLabel()
            }
            // Neu aufgebaut nach Ablauf der Frist: wieder ganz oben.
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
        // Verdeckt eine Unterseite im Bild, das die Uhr beim Verlassen macht.
        .overlay {
            if navigation.isCovered {
                Color.black.ignoresSafeArea()
            }
        }
        // Antippen einer Komplikation.
        .onOpenURL { url in
            guard let route = WatchRoute(url: url) else { return }
            navigation.open(route)
        }
        // Nach längerer Pause beginnt die App wieder auf der Startseite.
        .onChange(of: scenePhase) { old, phase in
            navigation.scenePhaseChanged(from: old, to: phase)
        }
    }

    // MARK: - Wasser

    private var waterCard: some View {
        let total = store.water.todayMilliliters
        let goal = store.water.goalMilliliters
        return VStack(alignment: .leading, spacing: 6) {
            card(
                title: "Wasser",
                detail: goal.map { "\(VitaFormat.number(total)) / \(VitaFormat.number($0)) ml" } ?? "Heute \(VitaFormat.number(total)) ml",
                // Bei großer Schrift zwei Zeilen statt abgeschnittenem Ziel.
                detailLines: goal.map { ["\(VitaFormat.number(total)) ml", "von \(VitaFormat.number($0))"] } ?? ["Heute", "\(VitaFormat.number(total)) ml"],
                systemImage: "drop.fill",
                tint: VitaPalette.water
            )
            if let goal, goal > 0 {
                ProgressView(value: min(Double(total) / Double(goal), 1))
                    .tint(VitaPalette.water)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Gewohnheiten

    private var habitsCard: some View {
        let habits = store.habits
        return HStack(spacing: 8) {
            // Der Ring steht an der Stelle der Kachel, damit der Titel Platz behält.
            if habits.items.isEmpty {
                WatchIconTile(systemImage: "checkmark", color: VitaPalette.habits)
            } else {
                WatchProgressRing(done: habits.doneCount, total: habits.items.count, lineWidth: 5)
                    .frame(width: 28, height: 28)
            }
            cardText(title: "Gewohnheiten", detail: habitsDetail)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var habitsDetail: String {
        let habits = store.habits
        if habits.isStale { return "Noch nicht geladen" }
        guard !habits.items.isEmpty else { return "Heute nichts fällig" }
        return "\(habits.doneCount) von \(habits.items.count)"
    }

    /// Ohne Stand vom iPhone kein „0 offen“, das wie „alles erledigt“ aussähe.
    private func listDetail(_ kind: WatchListKind) -> String {
        guard store.lists.state != nil else { return "Noch nicht geladen" }
        return "\(store.lists.openCount(kind)) offen"
    }

    private var weightDetail: String {
        guard let kilograms = store.state.kilograms else { return "Noch kein Wert" }
        return VitaFormat.kilograms(kilograms)
    }

    // MARK: - Bausteine

    private func card(
        title: String,
        detail: String,
        detailLines: [String] = [],
        systemImage: String,
        tint: Color
    ) -> some View {
        HStack(spacing: 8) {
            WatchIconTile(systemImage: systemImage, color: tint)
            cardText(title: title, detail: detail, detailLines: detailLines)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func cardText(title: String, detail: String, detailLines: [String] = []) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if detailLines.isEmpty {
                detailText(detail)
            } else {
                ViewThatFits(in: .horizontal) {
                    detailText(detail)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(detailLines, id: \.self) { detailText($0) }
                    }
                }
            }
        }
    }

    private func detailText(_ text: String) -> some View {
        Text(text)
            .font(.headline.monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }
}
