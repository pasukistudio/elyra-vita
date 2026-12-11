import SwiftUI

/// Startseite der Uhr: Gewicht und Wasser als zwei Einträge.
struct WatchHomeView: View {
    @Environment(WatchWeightStore.self) private var store

    private static let locale = Locale(identifier: "de_DE")

    var body: some View {
        NavigationStack {
            List {
                NavigationLink {
                    WaterEntryView()
                } label: {
                    row(
                        title: "Wasser",
                        detail: "Heute \(store.water.todayMilliliters.formatted(.number.locale(Self.locale))) ml",
                        systemImage: "drop.fill",
                        tint: .cyan
                    )
                }
                NavigationLink {
                    HabitsListView()
                } label: {
                    row(
                        title: "Gewohnheiten",
                        detail: habitsDetail,
                        systemImage: "checkmark.circle.fill",
                        tint: .green
                    )
                }
                NavigationLink {
                    ListsView(kind: .shopping)
                } label: {
                    row(
                        title: "Einkauf",
                        detail: "\(store.lists.openCount(.shopping)) offen",
                        systemImage: "cart.fill",
                        tint: .blue
                    )
                }
                NavigationLink {
                    ListsView(kind: .todo)
                } label: {
                    row(
                        title: "Aufgaben",
                        detail: "\(store.lists.openCount(.todo)) offen",
                        systemImage: "checklist",
                        tint: .purple
                    )
                }
                NavigationLink {
                    WeightEntryView()
                } label: {
                    row(title: "Gewicht", detail: weightDetail, systemImage: "scalemass.fill", tint: .teal)
                }
                WatchStandLabel()
            }
            .navigationTitle("Elyra Vita")
        }
    }

    private var habitsDetail: String {
        let habits = store.habits
        guard !habits.items.isEmpty else { return "Heute nichts fällig" }
        return "\(habits.doneCount) von \(habits.items.count) heute"
    }

    private var weightDetail: String {
        guard let kilograms = store.state.kilograms else { return "Noch kein Wert" }
        let value = kilograms.formatted(.number.precision(.fractionLength(1)).locale(Self.locale))
        return "Zuletzt \(value) kg"
    }

    private func row(title: String, detail: String, systemImage: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
    }
}
