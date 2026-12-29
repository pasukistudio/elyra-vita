import PasukiUI
import SwiftUI

/// Zeigt die wichtigsten Gesundheitswerte in einer gemeinsamen Karte an.
///
/// Die Karte ist ein eigener Baustein, unabhängig von der OverviewView.
struct DailyMetricsSummaryCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    // MARK: - Eingaben

    /// Die für den ausgewählten Tag aus Apple Health gelesenen Werte.
    let healthMetrics: HealthMetrics?

    /// Ob Apple Health verbunden wurde. Ohne Verbindung zeigt die Karte nur einen Hinweis.
    let isConnected: Bool

    /// Startet die Health-Verbindung aus dem Leerzustand.
    let onConnect: () -> Void

    /// Namensraum für den Zoom-Übergang zum Verlauf.
    let zoomNamespace: Namespace.ID?

    /// Öffnet die historische Detailansicht des ausgewählten Werts.
    let onMetricTap: (HealthTrendMetric) -> Void

    /// Breite der Symbolspalte; wächst mit der Schrift.
    @ScaledMetric(relativeTo: .title3) private var iconColumnWidth: CGFloat = 28

    init(
        healthMetrics: HealthMetrics? = nil,
        isConnected: Bool = true,
        zoomNamespace: Namespace.ID? = nil,
        onConnect: @escaping () -> Void = {},
        onMetricTap: @escaping (HealthTrendMetric) -> Void = { _ in }
    ) {
        self.healthMetrics = healthMetrics
        self.isConnected = isConnected
        self.zoomNamespace = zoomNamespace
        self.onConnect = onConnect
        self.onMetricTap = onMetricTap
    }

    /// Mindestbreite einer Kachel; wächst mit der Schrift.
    @ScaledMetric(relativeTo: .subheadline) private var tileMinimumWidth: CGFloat = 96

    // MARK: - Ansicht

    var body: some View {
        if isConnected {
            metricsList
        } else {
            connectHint
        }
    }

    /// Kompakter Leerzustand, solange Apple Health nicht verbunden ist. Nicht antippbar.
    private var connectHint: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: VitaSpacing.medium))
            : AnyLayout(HStackLayout(spacing: VitaSpacing.medium))
        return layout {
            Image(systemName: "heart.text.square.fill")
                .font(.title3)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text("Schritte, Distanz und Energie erscheinen hier, sobald Apple Health verbunden ist.")
                .font(.subheadline)
                .foregroundStyle(VitaPalette.quietText)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Verbinden", action: onConnect)
                .buttonStyle(.bordered)
                .fixedSize()
        }
        .padding(VitaMetrics.cardPadding)
        .vitaCardBackground()
    }

    /// Kompakte Kacheln: auf normaler Breite drei nebeneinander, bei großer Schrift weniger.
    private var metricsList: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: tileMinimumWidth), spacing: VitaSpacing.small)],
            spacing: VitaSpacing.small
        ) {
            metricTile(
                metric: .steps,
                title: "Schritte",
                value: integerText(healthMetrics?.steps, unit: nil),
                systemImage: "shoeprints.fill",
                color: VitaTone.green.text
            )
            metricTile(
                metric: .walkingRunningDistance,
                title: "Distanz",
                value: distanceText(healthMetrics?.walkingRunningDistanceKilometers),
                systemImage: "mappin.and.ellipse",
                color: VitaTone.blue.text
            )
            metricTile(
                metric: .activeEnergy,
                title: "Aktiv",
                value: integerText(healthMetrics?.activeEnergyKilocalories, unit: "kcal"),
                systemImage: "flame.fill",
                color: VitaTone.amber.text
            )
            metricTile(
                metric: .basalEnergy,
                title: "Ruheenergie",
                value: integerText(healthMetrics?.basalEnergyKilocalories, unit: "kcal"),
                systemImage: "figure.mind.and.body",
                color: VitaPalette.quietText
            )
            metricTile(
                metric: .totalEnergy,
                title: "Gesamt",
                value: integerText(healthMetrics?.totalEnergyKilocalories, unit: "kcal"),
                systemImage: "bolt.fill",
                color: VitaTone.amber.text
            )
        }
    }

    // MARK: - Kachel

    /// Eine Kachel mit Symbol, Wert und Bezeichnung; öffnet den Verlauf.
    private func metricTile(
        metric: HealthTrendMetric,
        title: String,
        value: String,
        systemImage: String,
        color: Color
    ) -> some View {
        Button {
            onMetricTap(metric)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: systemImage)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(color)
                    .frame(height: iconColumnWidth, alignment: .leading)
                    .accessibilityHidden(true)
                Text(value)
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(VitaPalette.quietText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(VitaPalette.card, in: RoundedRectangle(cornerRadius: VitaMetrics.innerRadius + 2, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: VitaMetrics.innerRadius + 2, style: .continuous))
        }
        .buttonStyle(.plain)
        .vitaZoomSource(id: metric, in: zoomNamespace)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityHint("Trend anzeigen")
        .accessibilityAddTraits(.isButton)
    }

    // MARK: - Formatierung

    private func integerText(_ value: Double?, unit: String?) -> String {
        let number = value.map { VitaFormat.number($0) } ?? "–"
        guard let unit else { return number }
        return "\(number) \(unit)"
    }

    private func distanceText(_ value: Double?) -> String {
        guard let value else { return "– km" }
        return "\(VitaFormat.decimal(value)) km"
    }
}

// MARK: - Vorschauen

#Preview("Tageswerte – Leerzustand") {
    DailyMetricsSummaryCard()
        .padding()
        .background(VitaPalette.background)
}

#Preview("Tageswerte – Dunkelmodus") {
    DailyMetricsSummaryCard()
        .padding()
        .background(VitaPalette.background)
        .preferredColorScheme(.dark)
}

#Preview("Tageswerte – Schmale Breite") {
    DailyMetricsSummaryCard()
        .frame(width: 340)
        .padding()
        .background(VitaPalette.background)
}
