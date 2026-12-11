import SwiftUI
import UIKit

// MARK: - VitaBrand

/// Die Hausfarbe von Elyra Vita; im dunklen Modus heller, damit sie lesbar bleibt.
/// Hausfarbe. Hell: 0A7C7F, auf Weiß etwa 5:1 Kontrast (WCAG AA verlangt 4,5:1).
enum VitaBrand {
    static var color: Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0x1F / 255, green: 0xA6 / 255, blue: 0xA9 / 255, alpha: 1)
                : UIColor(red: 0x0A / 255, green: 0x7C / 255, blue: 0x7F / 255, alpha: 1)
        })
    }
}

// MARK: - Farbsystem

/// Feste Bedeutungsfarben: jeder Bereich hat überall dieselbe Farbe.
/// „Erledigt“ ist dagegen immer die Akzentfarbe des Profils.
enum VitaPalette {
    static let calories = Color.orange
    static let protein = Color.pink
    static let carbohydrates = Color.yellow
    static let fat = Color.purple
    static let water = Color.blue
    static let weight = Color.indigo
    static let steps = Color.green
    static let distance = Color.cyan
    static let energy = Color.orange
    static let habits = Color.green
    static let tasks = Color.purple
    static let shopping = Color.blue
    static let recipes = Color.orange
    static let favorite = Color.yellow
    static let streak = Color.orange
}

// MARK: - Karte

/// Maße, die alle Karten gemeinsam nutzen.
enum VitaMetrics {
    static let cardRadius: CGFloat = 20
    static let cardPadding: CGFloat = 16
}

extension View {
    /// Nur der Kartenhintergrund, wenn der Inhalt eigene Abstände mitbringt.
    func vitaCardBackground() -> some View {
        background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: VitaMetrics.cardRadius, style: .continuous)
        )
    }

    /// Ruhige Karte ohne Rahmen und Schatten für alle Seiten.
    func vitaCard() -> some View {
        padding(VitaMetrics.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .vitaCardBackground()
    }
}

// MARK: - Bewegung und Rückmeldung

extension View {
    /// Abhak-Symbol: wechselt mit Symbol-Effekt, federt kurz und gibt Rückmeldung
    /// (Erfolg beim Erledigen, leichter Klick beim Zurücknehmen).
    func vitaCheck(isOn: Bool) -> some View {
        contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, value: isOn)
            .sensoryFeedback(trigger: isOn) { _, newValue in
                newValue ? .success : .impact(weight: .light)
            }
    }

    /// Quelle für den Zoom-Übergang, wenn ein Namensraum vorhanden ist.
    @ViewBuilder
    func vitaZoomSource(id: some Hashable, in namespace: Namespace.ID?) -> some View {
        if let namespace {
            matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
    }
}

// MARK: - Leerzustand

/// Einheitlicher Leerzustand auf Basis der Systemansicht.
struct VitaEmptyState<Actions: View>: View {
    let title: String
    let systemImage: String
    let message: String
    let tint: Color
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(title)
            } icon: {
                Image(systemName: systemImage).foregroundStyle(tint)
            }
        } description: {
            Text(message)
        } actions: {
            actions()
        }
    }
}

// MARK: - Abschnittskopf

/// Kopf eines Kartenabschnitts: Titel links, optional Detail rechts.
struct VitaSectionHeader: View {
    let title: String
    var detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.headline)
            Spacer()
            if let detail {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .animation(.smooth, value: detail)
            }
        }
    }
}

// MARK: - Fortschrittsring

struct VitaRing: View {
    let progress: Double
    let color: Color
    @ScaledMetric(relativeTo: .headline) private var size: CGFloat = 84

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.18), lineWidth: 9)
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(color, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.smooth, value: progress)
            Text(progress, format: .percent.precision(.fractionLength(0)))
                .font(.headline)
                .contentTransition(.numericText(value: progress))
                .animation(.smooth, value: progress)
        }
        .frame(width: min(size, 130), height: min(size, 130))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Kalorienziel")
        .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
    }
}
