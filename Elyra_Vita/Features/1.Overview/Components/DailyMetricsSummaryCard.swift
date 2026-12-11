import PasukiUI
import SwiftUI

/// Zeigt die wichtigsten Gesundheitswerte in einer gemeinsamen Karte an.
///
/// Die Karte ist bewusst als eigener Baustein aufgebaut, damit die
/// Tageswerte später unabhängig von der OverviewView erweitert werden können.
struct DailyMetricsSummaryCard: View {
    // MARK: - Eingaben

    /// Die aktuell ausgewählte Akzentfarbe der App.
    let accentColor: Color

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
        accentColor: Color,
        healthMetrics: HealthMetrics? = nil,
        isConnected: Bool = true,
        zoomNamespace: Namespace.ID? = nil,
        onConnect: @escaping () -> Void = {},
        onMetricTap: @escaping (HealthTrendMetric) -> Void = { _ in }
    ) {
        self.accentColor = accentColor
        self.healthMetrics = healthMetrics
        self.isConnected = isConnected
        self.zoomNamespace = zoomNamespace
        self.onConnect = onConnect
        self.onMetricTap = onMetricTap
    }

    // MARK: - Layout

    /// Mindesthöhe einer Zeile; bei großer Schrift darf sie wachsen.
    private static let metricRowHeight: CGFloat = 48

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
        HStack(spacing: 12) {
            Image(systemName: "heart.text.square.fill")
                .font(.title3)
                .foregroundStyle(accentColor)
                .accessibilityHidden(true)
            Text("Schritte, Distanz und Energie erscheinen hier, sobald Apple Health verbunden ist.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button("Verbinden", action: onConnect)
                .buttonStyle(.bordered)
        }
        .padding(VitaMetrics.cardPadding)
        .vitaCardBackground()
    }

    private var metricsList: some View {
        VStack(spacing: 0) {
            metricRow(
                metric: .steps,
                title: "Schritte",
                value: integerText(healthMetrics?.steps, unit: "Schritte"),
                systemImage: "shoeprints.fill",
                color: VitaPalette.steps
            )

            metricDivider

            metricRow(
                metric: .walkingRunningDistance,
                title: "Geh-/Laufdistanz",
                value: distanceText(healthMetrics?.walkingRunningDistanceKilometers),
                systemImage: "mappin.and.ellipse",
                color: VitaPalette.distance
            )

            metricDivider

            metricRow(
                metric: .activeEnergy,
                title: "Aktiv verbrannt",
                value: integerText(healthMetrics?.activeEnergyKilocalories, unit: "kcal"),
                systemImage: "figure.run",
                color: VitaPalette.energy
            )

            metricDivider

            metricRow(
                metric: .basalEnergy,
                title: "Ruheenergie",
                value: integerText(healthMetrics?.basalEnergyKilocalories, unit: "kcal"),
                systemImage: "figure.mind.and.body",
                color: .secondary
            )

            metricDivider

            metricRow(
                metric: .totalEnergy,
                title: "Gesamtverbrauch",
                value: integerText(healthMetrics?.totalEnergyKilocalories, unit: "kcal"),
                systemImage: "bolt.fill",
                color: VitaPalette.energy
            )

        }
        .padding(.horizontal, VitaMetrics.cardPadding)
        .padding(.vertical, 4)
        .vitaCardBackground()
    }

    // MARK: - Gesundheitszeile

    /// Baut eine einzelne Zeile mit Icon, Bezeichnung und Wert auf.
    private func metricRow(
        metric: HealthTrendMetric,
        title: String,
        value: String,
        systemImage: String,
        color: Color
    ) -> some View {
        Button {
            onMetricTap(metric)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(color)
                    .frame(width: iconColumnWidth)

                Text(title)
                    .font(.body)
                    .lineLimit(1)

                Spacer(minLength: 10)

                Text(value)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 10)
            .frame(minHeight: Self.metricRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .vitaZoomSource(id: metric, in: zoomNamespace)
        .accessibilityHint("Trend anzeigen")
    }

    /// Trennt die Gesundheitszeilen, ohne die Icon-Spalte zu durchschneiden.
    private var metricDivider: some View {
        Divider()
            .padding(.leading, iconColumnWidth + 14)
    }

    // MARK: - Formatierung

    private func integerText(_ value: Double?, unit: String) -> String {
        guard let value else { return "– \(unit)" }
        return "\(VitaFormat.number(value)) \(unit)"
    }

    private func distanceText(_ value: Double?) -> String {
        guard let value else { return "– km" }
        return "\(VitaFormat.decimal(value)) km"
    }
}

// MARK: - Vorschauen

#Preview("Tageswerte – Leerzustand") {
    DailyMetricsSummaryCard(accentColor: .teal)
        .padding()
        .background(Color(.systemGroupedBackground))
}

#Preview("Tageswerte – Dunkelmodus") {
    DailyMetricsSummaryCard(accentColor: .teal)
        .padding()
        .background(Color(.systemGroupedBackground))
        .preferredColorScheme(.dark)
}

#Preview("Tageswerte – Schmale Breite") {
    DailyMetricsSummaryCard(accentColor: .teal)
        .frame(width: 340)
        .padding()
        .background(Color(.systemGroupedBackground))
}
