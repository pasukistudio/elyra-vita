import SwiftUI

/// Heute fällige Gewohnheiten: der Kreis hakt ab oder nimmt zurück, die Zeile
/// öffnet das Detail. Oben, was jetzt dran ist, darunter Späteres gedimmt,
/// geschaffte zuletzt (gleiche Regel wie das Widget). Eine eben abgehakte
/// Gewohnheit bleibt kurz an ihrem Platz, bevor sie zu „Geschafft“ rückt.
struct HabitsListView: View {
    @Environment(WatchWeightStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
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
                WatchHintCard(
                    title: "Noch nicht für heute geladen", message: "Öffne Elyra Vita einmal auf dem iPhone.", tone: .habits
                )
            } else if habits.items.isEmpty {
                WatchHintCard(
                    title: "Heute nichts fällig", message: "Wochen- und Monatsziele findest du auf dem iPhone.",
                    systemImage: "repeat", tone: .habits
                )
            } else {
                progress
                section("Jetzt dran", groups[.now])
                section("Später", groups[.later], isLater: true)
                section("Geschafft", groups[.done])
            }
            if !habits.isStale { WatchStandLabel() }
        }
        .watchDenseList()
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

    /// „3 von 6 geschafft“, gleiche Worte wie auf dem iPhone.
    static func headline(done: Int, total: Int) -> String {
        if total == 0 { return "Heute nichts fällig" }
        guard done >= total else { return "\(done) von \(total) geschafft" }
        return total == 1 ? "Heute geschafft" : "Alle \(total) geschafft"
    }

    private var progress: some View {
        let done = store.habits.doneCount
        let total = store.habits.items.count
        return WatchProgressHeader(title: Self.headline(done: done, total: total), done: done, total: total, tone: .habits)
            .watchHeaderRow()
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [WatchHabitItem]?, isLater: Bool = false) -> some View {
        if let items, !items.isEmpty {
            Section {
                ForEach(items) { row($0, isLater: isLater) }
            } header: {
                WatchSectionTitle(text: title)
            }
        }
    }

    private func row(_ item: WatchHabitItem, isLater: Bool) -> some View {
        WatchCheckRow(
            check: WatchCheckButton(isDone: item.isDone, title: item.name) { check(item) },
            accessibilityValue: [item.isDone ? "erledigt" : "offen", item.time.map { "\($0) Uhr" }]
                .compactMap { $0 }.joined(separator: ", "),
            open: { opened = item.id }
        ) {
            HStack(spacing: 8) {
                // Kleiner als auf der Startseite, damit Namen auch auf kleinen Uhren
                // passen; bei sehr großer Schrift gehört die Breite dem Namen.
                if !dynamicTypeSize.isAccessibilitySize {
                    WatchSymbolField(systemImage: item.displaySymbol, color: item.displayColor, size: 28)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.name)
                        // Späteres und Geschafftes: gut lesbar, aber zurückgenommen.
                        .foregroundStyle(item.isDone || isLater ? VitaPalette.quietText : .primary)
                        .lineLimit(3)
                        .minimumScaleFactor(0.85)
                    if let time = item.time {
                        Text(time)
                            .font(.footnote)
                            .foregroundStyle(VitaPalette.quietText)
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
            WatchDetailPage {
                WatchDetailTitle(title: item.name) {
                    WatchSymbolField(systemImage: item.displaySymbol, color: item.displayColor)
                }
                Group {
                    if let time = item.time {
                        Text("\(item.isDone ? "Geschafft" : "Offen") · \(time) Uhr")
                    } else {
                        Text(item.isDone ? "Heute geschafft" : "Heute offen")
                    }
                }
                .font(.footnote)
                .foregroundStyle(item.isDone ? VitaTone.done.text : VitaPalette.quietText)
            } action: {
                WatchDetailCheckButton(title: item.isDone ? "Zurücknehmen" : "Abhaken", isDone: item.isDone, tone: .habits) {
                    store.habits.toggle(item)
                    dismiss()
                }
            }
            // Ohne Titel: „Gewohnheit“ würde bei großer Schrift abgeschnitten, der Name steht groß darunter.
        } else {
            Text("Diese Gewohnheit ist heute nicht mehr fällig.")
                .font(.footnote)
                .foregroundStyle(VitaPalette.quietText)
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
        guard let colorName else { return VitaTone.habits.text }
        return HabitColor.resolved(colorName).color
    }
}
