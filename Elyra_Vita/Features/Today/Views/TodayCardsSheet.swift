import SwiftUI

// MARK: - TodayCardsSheet

/// „Karten anpassen“: Reihenfolge der Heute-Karten per Ziehen, Sichtbarkeit per
/// Schalter. Änderungen gelten sofort und bleiben gespeichert.
struct TodayCardsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(TodayCardLayout.storageKey) private var layoutData = Data()

    private var layout: TodayCardLayout {
        TodayCardLayout(data: layoutData)
    }

    private func change(_ update: (inout TodayCardLayout) -> Void) {
        var copy = layout
        update(&copy)
        layoutData = copy.data
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(layout.order) { card in
                        row(card)
                    }
                    .onMove { source, destination in
                        change { $0.move(fromOffsets: source, toOffset: destination) }
                    }
                } header: {
                    Text("Ziehen zum Sortieren")
                } footer: {
                    Text("Der Tagesstreifen bleibt immer oben. Gewohnheiten erscheinen nur, wenn am Tag welche fällig sind, Aufgaben nur, wenn es eine Liste gibt.")
                }

                Section {
                    Button("Standard wiederherstellen", systemImage: "arrow.counterclockwise") {
                        withAnimation { change { $0.reset() } }
                    }
                    .disabled(layout.isStandard)
                    .accessibilityIdentifier("todayCards.reset")
                }
            }
            .vitaList()
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Karten anpassen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig", systemImage: "checkmark") { dismiss() }
                        .accessibilityIdentifier("todayCards.done")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .vitaSheetBackground()
        .presentationDragIndicator(.visible)
    }

    private func row(_ card: TodayCard) -> some View {
        let visible = layout.isVisible(card)
        return Toggle(isOn: Binding(
            get: { visible },
            set: { newValue in
                withAnimation { change { $0.setVisible(newValue, for: card) } }
            }
        )) {
            HStack(spacing: VitaSpacing.medium) {
                VitaIconTile(systemImage: card.systemImage, color: card.color)
                Text(card.title)
                    .foregroundStyle(visible ? .primary : .secondary)
            }
        }
        .sensoryFeedback(.selection, trigger: visible)
        .accessibilityIdentifier("todayCards.toggle.\(card.rawValue)")
    }
}

#Preview("Karten anpassen") {
    TodayCardsSheet()
}
