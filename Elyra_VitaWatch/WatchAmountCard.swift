import SwiftUI

/// Der Wert, den die Digital Crown gerade einstellt, groß auf einer Karte.
/// Gleich für Wasser und Gewicht.
struct WatchAmountCard: View {
    let value: String
    let unit: String
    let detail: String
    let tone: VitaTone
    @ScaledMetric(relativeTo: .largeTitle) private var size = 38.0

    var body: some View {
        WatchHeaderCard(verticalPadding: 8) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value)
                        .font(.system(size: min(size, 46), weight: .bold).monospacedDigit())
                    Text(unit)
                        .font(.headline)
                        .foregroundStyle(tone.text)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(VitaPalette.quietText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
        // Sonst schrumpft die Zahl, obwohl noch Platz ist.
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Mit der Digital Crown ändern")
    }
}

extension View {
    /// Eingabeseite ohne Scrollen: Der freie Streifen am unteren Rand zählt mit,
    /// sonst fehlt der Platz für die Bedienhilfe schon auf großen Uhren.
    func watchEntryPage() -> some View {
        frame(maxHeight: .infinity, alignment: .top)
            .padding(.bottom, 8)
            .ignoresSafeArea(.container, edges: .bottom)
    }
}

/// Kleine Bedienhilfe unter dem Hauptknopf. Reicht die Höhe nicht (kleine Uhr, große
/// Schrift), entfällt sie, damit der Knopf ganz zu sehen bleibt.
struct WatchCrownHint: View {
    var body: some View {
        ViewThatFits(in: .vertical) {
            Text("Zum Ändern Crown drehen")
                .font(.footnote)
                .foregroundStyle(VitaPalette.quietText)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Color.clear.frame(height: 0)
        }
        .layoutPriority(-1)
        .accessibilityHidden(true)
    }
}
