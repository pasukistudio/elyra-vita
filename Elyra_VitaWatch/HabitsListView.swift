import SwiftUI
import UIKit

/// Heute fällige Gewohnheiten: der Kreis hakt ab oder nimmt zurück, die Zeile
/// öffnet das Detail. Oben, was jetzt dran ist, darunter Späteres gedimmt,
/// erledigte zuletzt (gleiche Regel wie das Widget). Eine eben abgehakte
/// Gewohnheit bleibt kurz an ihrem Platz, bevor sie zu „Erledigt“ rückt.
struct HabitsListView: View {
    @Environment(WatchWeightStore.self) private var store
    @State private var opened: UUID?
    /// Eben abgehakt, steht noch an ihrem Platz (Wert unbenutzt: Der Abschnitt
    /// ergibt sich aus der Uhrzeit).
    @State private var hold = WatchCheckHold<Bool>()

    var body: some View {
        // Jede Minute neu, damit Späteres rechtzeitig nach oben rückt.
        TimelineView(.everyMinute) { context in
            list(at: context.date)
        }
    }

    private func list(at date: Date) -> some View {
        let habits = store.habits
        let minute = HabitAgenda.minuteOfDay(date)
        // Gehalten: einsortiert, als wäre sie noch offen.
        let placedDone = { (item: WatchHabitItem) in hold.placed(item.isDone, id: item.id, isDone: item.isDone) { _, _ in false } }
        let groups = Dictionary(grouping: HabitAgenda.sorted(
            habits.items, atMinute: minute, isDone: placedDone, minutes: \.clockMinutes
        )) { HabitAgenda.slot(isDone: placedDone($0), minutes: $0.clockMinutes, atMinute: minute) }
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
        .navigationDestination(item: $opened) { HabitDetailView(habitID: $0) }
        .watchCheckHold($hold)
    }

    /// Kreis angetippt: abhaken und kurz stehen lassen, oder zurücknehmen.
    private func check(_ item: WatchHabitItem) {
        guard hold.acceptsTap(now: .now) else { return }
        store.habits.toggle(item)
        if item.isDone {
            hold.release(item.id)
        } else {
            hold.hold(item.id, at: true, now: .now)
            WatchCheckAnnouncement.checked(item.name)
        }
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
        WatchCheckRow(
            check: WatchCheckButton(isDone: item.isDone, title: item.name) { check(item) },
            accessibilityValue: [item.isDone ? "erledigt" : "offen", item.time.map { "\($0) Uhr" }]
                .compactMap { $0 }.joined(separator: ", "),
            open: { opened = item.id }
        ) {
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
            }
        }
        .watchCard()
    }
}

/// Eine Gewohnheit groß: Name, Uhrzeit, Stand und ein großer Knopf zum
/// Abhaken oder Zurücknehmen. Danach geht es zurück zur Liste.
private struct HabitDetailView: View {
    @Environment(WatchWeightStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let habitID: UUID

    var body: some View {
        // Immer der aktuelle Stand; ist die Gewohnheit weg, bleibt nur der Hinweis.
        if let item = store.habits.items.first(where: { $0.id == habitID }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        WatchIconTile(systemImage: item.displaySymbol, color: item.displayColor)
                        Text(item.name)
                            .font(.headline)
                            .lineLimit(4)
                            .minimumScaleFactor(0.8)
                    }
                    Group {
                        if let time = item.time {
                            Text("\(item.isDone ? "Erledigt" : "Offen") · \(time) Uhr")
                        } else {
                            Text(item.isDone ? "Heute erledigt" : "Heute offen")
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(item.isDone ? Color.accentColor : .secondary)
                    WatchDetailCheckButton(title: item.isDone ? "Zurücknehmen" : "Abhaken", isDone: item.isDone) {
                        store.habits.toggle(item)
                        dismiss()
                    }
                    .padding(.top, 4)
                }
            }
            // Ohne Titel: „Gewohnheit“ würde bei großer Schrift abgeschnitten, der Name steht groß darunter.
        } else {
            Text("Diese Gewohnheit ist heute nicht mehr fällig.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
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
