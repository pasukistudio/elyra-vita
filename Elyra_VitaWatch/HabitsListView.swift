import SwiftUI

/// Heute fällige Gewohnheiten: antippen zum Abhaken oder Zurücknehmen.
struct HabitsListView: View {
    @Environment(WatchWeightStore.self) private var store

    var body: some View {
        let habits = store.habits
        List {
            if habits.items.isEmpty {
                Text("Heute ist nichts fällig. Wochen- und Monatsziele findest du auf dem iPhone.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(habits.items) { item in
                    Button { habits.toggle(item) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(item.isDone ? Color.green : Color.secondary)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(item.name)
                                    .strikethrough(item.isDone)
                                    .foregroundStyle(item.isDone ? .secondary : .primary)
                                    .lineLimit(2)
                                if let time = item.time {
                                    Text(time)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .accessibilityValue(item.isDone ? "erledigt" : "offen")
                }
            }
        }
        .navigationTitle("Gewohnheiten")
    }
}
