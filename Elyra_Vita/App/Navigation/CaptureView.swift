import PasukiUI
import SwiftUI

// MARK: - CaptureAction

/// Was im Blatt „Erfassen“ gewählt wurde. Die Ausführung übernimmt ContentView,
/// damit dieselben Dialoge wie auf den Seiten geöffnet werden.
enum CaptureAction: Equatable {
    case meal
    case scan
    case water
    case quickWater(Int)
    case weight
    case habits
}

// MARK: - CaptureView

/// Schnellaktionen hinter dem abgesetzten Erfassen-Tab.
struct CaptureView: View {
    let selectedDate: Date
    let accentColor: Color
    let waterFavorites: [Int]
    let onSelect: (CaptureAction) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title2) private var iconSize = 40.0


    private var columns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: count)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VitaSpacing.large) {
                    LazyVGrid(columns: columns, spacing: VitaSpacing.medium) {
                        tile("Mahlzeit", detail: "Frühstück bis Snack", systemImage: "fork.knife",
                             color: VitaPalette.calories, id: "meal") { onSelect(.meal) }
                        tile("Wasser", detail: "Menge wählen", systemImage: "drop.fill",
                             color: VitaPalette.water, id: "water") { onSelect(.water) }
                        tile("Gewicht", detail: "Neuer Messwert", systemImage: "scalemass.fill",
                             color: VitaPalette.weight, id: "weight") { onSelect(.weight) }
                        tile("Gewohnheit", detail: "Abhaken in Planen", systemImage: "checkmark.seal.fill",
                             color: VitaPalette.habits, id: "habits") { onSelect(.habits) }
                    }

                    if !waterFavorites.isEmpty {
                        Text("Wasser schnell")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        quickWaterButtons
                    }

                    Text("Weiteres")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Button { onSelect(.scan) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "barcode.viewfinder")
                                .font(.title3)
                                .foregroundStyle(accentColor)
                                .frame(width: iconSize)
                            Text("Barcode scannen")
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .frame(minHeight: 44)
                        .vitaCard()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("capture.scan")
                }
                .padding(VitaSpacing.page)
            }
            .appBackground()
            .navigationTitle(BookingDayTitle.title("Erfassen", for: selectedDate))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }

    private var quickWaterButtons: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            ForEach(waterFavorites.prefix(4), id: \.self) { milliliters in
                Button { onSelect(.quickWater(milliliters)) } label: {
                    Text("+\(VitaFormat.water(milliliters))")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(VitaPalette.water.opacity(0.15), in: Capsule())
                        .foregroundStyle(VitaPalette.water.vitaReadable)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(milliliters) Milliliter Wasser hinzufügen")
                .accessibilityIdentifier("capture.quickWater.\(milliliters)")
            }
        }
    }

    private func tile(
        _ title: String,
        detail: String,
        systemImage: String,
        color: Color,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                VitaIconTile(systemImage: systemImage, color: color, size: 36)
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .vitaCard()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("capture.\(id)")
    }
}

#Preview("Erfassen") {
    CaptureView(selectedDate: .now, accentColor: VitaBrand.color, waterFavorites: [150, 250, 330, 500]) { _ in }
}
