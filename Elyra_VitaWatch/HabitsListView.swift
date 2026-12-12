import SwiftUI
import UIKit

/// Heute fällige Gewohnheiten: antippen zum Abhaken oder Zurücknehmen.
struct HabitsListView: View {
    @Environment(WatchWeightStore.self) private var store

    var body: some View {
        let habits = store.habits
        List {
            if habits.isStale {
                Label("Noch nicht für heute geladen. Öffne Elyra Vita einmal auf dem iPhone.", systemImage: "iphone.gen3.radiowaves.left.and.right")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if habits.items.isEmpty {
                Text("Heute ist nichts fällig. Wochen- und Monatsziele findest du auf dem iPhone.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                progress
                ForEach(habits.items) { item in
                    row(item)
                }
            }
            WatchStandLabel()
        }
        // "Gewohnheiten" würde neben der Uhrzeit auf kleinen Uhren abgeschnitten.
        .navigationTitle("Heute")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var progress: some View {
        let done = store.habits.doneCount
        let total = store.habits.items.count
        return ZStack {
            WatchProgressRing(done: done, total: total, lineWidth: 8)
            VStack(spacing: 0) {
                Text("\(done)")
                    .font(.title2.weight(.bold).monospacedDigit())
                    .contentTransition(.numericText(value: Double(done)))
                Text("von \(total)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 82, height: 82)
        .frame(maxWidth: .infinity)
        .listRowBackground(Color.clear)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(done) von \(total) erledigt")
    }

    private func row(_ item: WatchHabitItem) -> some View {
        Button { store.habits.toggle(item) } label: {
            HStack(spacing: 6) {
                // Kleiner als auf der Startseite, damit Namen auch auf kleinen Uhren passen.
                WatchIconTile(systemImage: item.displaySymbol, color: item.displayColor, size: 22)
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.name)
                        .foregroundStyle(item.isDone ? .secondary : .primary)
                        .lineLimit(2)
                    if let time = item.time {
                        Text(time)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                WatchCheckmark(isDone: item.isDone)
            }
        }
        .watchCard()
        .accessibilityValue(item.isDone ? "erledigt" : "offen")
    }
}

extension WatchHabitItem {
    /// Symbol vom iPhone; ohne oder mit auf der Uhr unbekanntem Namen ein Blatt.
    var displaySymbol: String {
        if let symbolName, HabitSymbols.isAvailable(symbolName) { return symbolName }
        return "leaf.fill"
    }

    /// Eigene Farbe, sonst das Grün der Gewohnheiten.
    var displayColor: Color {
        guard let colorName else { return VitaPalette.habits }
        return HabitColor.resolved(colorName).color
    }
}
