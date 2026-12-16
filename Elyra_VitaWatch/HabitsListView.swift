import SwiftUI
import UIKit

/// Heute fällige Gewohnheiten: antippen zum Abhaken oder Zurücknehmen.
/// Oben, was jetzt dran ist, darunter Späteres gedimmt, erledigte zuletzt
/// (gleiche Regel wie das Widget).
struct HabitsListView: View {
    @Environment(WatchWeightStore.self) private var store

    var body: some View {
        // Jede Minute neu, damit Späteres rechtzeitig nach oben rückt.
        TimelineView(.everyMinute) { context in
            list(at: context.date)
        }
    }

    private func list(at date: Date) -> some View {
        let habits = store.habits
        let minute = HabitAgenda.minuteOfDay(date)
        let groups = Dictionary(grouping: HabitAgenda.sorted(
            habits.items, atMinute: minute, isDone: \.isDone, minutes: \.clockMinutes
        )) { HabitAgenda.slot(isDone: $0.isDone, minutes: $0.clockMinutes, atMinute: minute) }
        return List {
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
                section("Jetzt dran", groups[.now])
                section("Später", groups[.later], isLater: true)
                section("Erledigt", groups[.done])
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

    @ViewBuilder
    private func section(_ title: String, _ items: [WatchHabitItem]?, isLater: Bool = false) -> some View {
        if let items, !items.isEmpty {
            Section(title) {
                ForEach(items) { item in
                    row(item)
                        // Später: sichtbar, aber zurückgenommen.
                        .opacity(isLater ? 0.6 : 1)
                }
            }
        }
    }

    private func row(_ item: WatchHabitItem) -> some View {
        Button { store.habits.toggle(item) } label: {
            HStack(spacing: 6) {
                // Kleiner als auf der Startseite, damit Namen auch auf kleinen Uhren passen.
                WatchIconTile(systemImage: item.displaySymbol, color: item.displayColor, size: 22)
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.name)
                        .foregroundStyle(item.isDone ? .secondary : .primary)
                        .lineLimit(3)
                        .minimumScaleFactor(0.85)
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
