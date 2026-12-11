import SwiftUI

/// Verwaltet die Wasser-Favoriten: frei wählbare Mengen, die auch auf der Uhr
/// als Schnellwahl erscheinen.
struct WaterFavoritesView: View {
    @State private var favorites = WaterFavorites.load()
    @State private var newAmount = 250
    @State private var isAdding = false

    private static let locale = Locale(identifier: "de_DE")

    var body: some View {
        List {
            Section {
                ForEach(favorites, id: \.self) { milliliters in
                    Label {
                        Text("\(milliliters.formatted(.number.locale(Self.locale))) ml")
                    } icon: {
                        Image(systemName: "drop.fill").foregroundStyle(VitaPalette.water)
                    }
                }
                .onDelete { offsets in
                    favorites.remove(atOffsets: offsets)
                    persist()
                }
            } footer: {
                Text("Diese Mengen erscheinen auf der Uhr als Schnellwahl. Höchstens \(WaterFavorites.maxCount).")
            }

            Section {
                if favorites.count < WaterFavorites.maxCount {
                    Button("Menge hinzufügen", systemImage: "plus.circle.fill") {
                        isAdding = true
                    }
                }
                Button("Standard wiederherstellen", systemImage: "arrow.counterclockwise") {
                    favorites = WaterFavorites.defaults
                    persist()
                }
            }
        }
        .navigationTitle("Wasser-Favoriten")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
        .sheet(isPresented: $isAdding) { addSheet }
    }

    private var addSheet: some View {
        NavigationStack {
            Form {
                Stepper(
                    value: $newAmount,
                    in: WaterFavorites.range,
                    step: WaterFavorites.step
                ) {
                    Text("\(newAmount.formatted(.number.locale(Self.locale))) ml")
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .contentTransition(.numericText())
                }
            }
            .navigationTitle("Neue Menge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { isAdding = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Hinzufügen") {
                        favorites.append(newAmount)
                        persist()
                        isAdding = false
                    }
                }
            }
        }
        .presentationDetents([.height(220)])
    }

    private func persist() {
        WaterFavorites.save(favorites)
        favorites = WaterFavorites.load()
        WatchSync.shared.connector.pushState(force: false)
    }
}
