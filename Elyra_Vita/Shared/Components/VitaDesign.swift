import Charts
import SwiftUI
import UIKit

// Designsystem von Elyra Vita (Optik 2.0).
//
// Regeln in Kürze:
// - Jede Bedeutung hat überall dieselbe Farbe (`VitaPalette`). „Erledigt“,
//   Auswahl und Bedienelemente nutzen die Akzentfarbe des Profils
//   (`elyraAccentColor`).
// - Karten: ruhige Fläche ohne Rand und Schatten, Radius 24 (`VitaMetrics`).
// - Schrift nur über Textstile oder `@ScaledMetric`, damit Dynamic Type bis AX
//   sauber skaliert.
// - Schrift auf farbiger Fläche immer über `vitaOnColor`, farbige Schrift über
//   `vitaReadable`: beide halten WCAG 4,5:1 ein, auch bei eigener Akzentfarbe.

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
///
/// Diese Farben sind für Flächen, Balken, Ringe und Symbole gedacht. Als
/// Schriftfarbe `vitaReadable` anhängen (z. B. `VitaPalette.calories.vitaReadable`),
/// sonst ist Orange, Gelb oder Cyan auf Weiß nicht lesbar.
enum VitaPalette {
    // Ernährung
    static let calories = Color.orange
    static let protein = Color.pink
    static let carbohydrates = Color.yellow
    static let fat = Color.teal
    static let water = Color.cyan
    static let recipes = Color(red: 0.95, green: 0.40, blue: 0.30)
    static let favorite = Color.yellow

    // Körper und Bewegung
    static let weight = Color.purple
    static let health = Color.red
    static let steps = Color.green
    static let distance = Color.cyan
    static let energy = Color.orange

    // Planen
    static let habits = Color.green
    static let tasks = Color.indigo
    static let shopping = Color.mint
    static let streak = Color.orange

    // Flächen
    static let background = Color(uiColor: .systemGroupedBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)

    /// Gelb als Schrift, z. B. für „K 180 g“. Kurzform für `carbohydrates.vitaReadable`.
    static var carbohydratesText: Color { carbohydrates.vitaReadable }
}

// MARK: - Kontrast

/// Kontrastberechnung nach WCAG 2.1 (relative Leuchtdichte).
enum VitaContrast {
    /// Mindestkontrast für normalen Text.
    static let minimumText: Double = 4.5

    /// Fast Schwarz statt reinem Schwarz: wirkt auf hellen Farben ruhiger.
    static let darkText = UIColor(white: 0.08, alpha: 1)

    static func luminance(_ color: UIColor) -> Double {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return 0 }
        func linear(_ value: CGFloat) -> Double {
            let channel = min(max(Double(value), 0), 1)
            return channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    static func ratio(_ first: UIColor, _ second: UIColor) -> Double {
        let a = luminance(first)
        let b = luminance(second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// Weiß, wenn es auf `background` ausreichend lesbar ist, sonst fast Schwarz.
    /// Beispiele: Hausfarbe hell → Weiß (5:1), Hausfarbe dunkel, Türkis, Gelb,
    /// Orange → Schwarz.
    static func foreground(on background: UIColor) -> UIColor {
        let white = UIColor.white
        if ratio(white, background) >= minimumText { return white }
        return ratio(white, background) >= ratio(darkText, background) ? white : darkText
    }

    /// Dunkelt (heller Hintergrund) oder hellt (dunkler Hintergrund) `color`
    /// so weit ab, bis sie als Schrift `minimum` erreicht. Lesbare Farben bleiben unverändert.
    static func readable(_ color: UIColor, on background: UIColor, minimum: Double = minimumText) -> UIColor {
        guard ratio(color, background) < minimum else { return color }
        let target: UIColor = luminance(background) > 0.4 ? .black : .white
        var candidate = color
        for step in 1 ... 20 {
            candidate = mix(color, target, amount: CGFloat(step) * 0.05)
            if ratio(candidate, background) >= minimum { break }
        }
        return candidate
    }

    private static func mix(_ first: UIColor, _ second: UIColor, amount: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        first.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        second.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(
            red: r1 + (r2 - r1) * amount,
            green: g1 + (g2 - g1) * amount,
            blue: b1 + (b2 - b1) * amount,
            alpha: a1
        )
    }
}

extension Color {
    /// Schriftfarbe für Text und Symbole **auf** einer Fläche in dieser Farbe:
    /// Weiß oder fast Schwarz, je nach Kontrast. Passt sich Hell/Dunkel an.
    var vitaOnColor: Color {
        let base = UIColor(self)
        return Color(uiColor: UIColor { traits in
            VitaContrast.foreground(on: base.resolvedColor(with: traits))
        })
    }

    /// Fläche für weiße Symbole (Symbolkacheln, Rezeptbild): die Farbe wird nur so
    /// weit abgedunkelt, dass Weiß darauf 3:1 erreicht (WCAG 1.4.11 für Grafiken).
    /// Orange, Grün und Cyan werden dadurch etwas satter, Lila und Indigo bleiben gleich.
    var vitaSymbolFill: Color {
        let base = UIColor(self)
        return Color(uiColor: UIColor { traits in
            VitaContrast.readable(base.resolvedColor(with: traits), on: .white, minimum: 3)
        })
    }

    /// Diese Farbe als Schriftfarbe auf Karte und Seitenhintergrund, bei Bedarf
    /// abgedunkelt (hell) oder aufgehellt (dunkel), damit sie 4,5:1 erreicht.
    var vitaReadable: Color {
        let base = UIColor(self)
        return Color(uiColor: UIColor { traits in
            let color = base.resolvedColor(with: traits)
            // Gegen beide Flächen prüfen; die kritischere gewinnt.
            let card = UIColor.secondarySystemGroupedBackground.resolvedColor(with: traits)
            let page = UIColor.systemGroupedBackground.resolvedColor(with: traits)
            let onCard = VitaContrast.readable(color, on: card)
            return VitaContrast.readable(onCard, on: page)
        })
    }
}

// MARK: - Maße und Abstände

/// Maße, die alle Karten gemeinsam nutzen.
enum VitaMetrics {
    static let cardRadius: CGFloat = 24
    static let cardPadding: CGFloat = 16
    /// Kleinere Flächen in Karten (Kacheln, Felder).
    static let innerRadius: CGFloat = 16
}

/// Abstände des Rasters (Vielfache von 2 und 4 wie im Prototyp).
enum VitaSpacing {
    static let xxSmall: CGFloat = 4
    static let xSmall: CGFloat = 6
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let large: CGFloat = 16
    static let xLarge: CGFloat = 24
    /// Seitenrand von Karten und Leisten.
    static let page: CGFloat = 16
    /// Abstand zwischen Karten untereinander.
    static let cards: CGFloat = 14
    /// Luft zwischen Umschalter/Tagesstreifen und erster Karte.
    static let belowHeader: CGFloat = 6
}

// MARK: - Typografie

extension Font {
    /// Große Kennzahl einer Karte („1.095“). Skaliert mit Dynamic Type.
    static let vitaHero = Font.largeTitle.weight(.bold).monospacedDigit()
    /// Wert in Karten („80,6 kg“).
    static let vitaValue = Font.title2.weight(.bold).monospacedDigit()
    /// Kleine Kennzahl („2.200“ neben dem Ring).
    static let vitaStat = Font.title3.weight(.semibold).monospacedDigit()
    /// Kartentitel.
    static let vitaCardTitle = Font.headline
    /// Beschriftung unter Werten.
    static let vitaLabel = Font.subheadline
    /// Kleine Mengenangaben in Balken.
    static let vitaCaption = Font.caption.weight(.semibold).monospacedDigit()
}

// MARK: - Zahlen

/// Einheitliche Zahlenformate: immer deutsch mit Tausenderpunkt („1.095“),
/// unabhängig von der Region des Geräts. Wasser immer in ml.
enum VitaFormat {
    static let locale = Locale(identifier: "de_DE")

    /// Ganze Zahl mit Tausenderpunkt: 1095 → „1.095“.
    static func number(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }

    /// Gerundete Zahl mit Tausenderpunkt: 1094,6 → „1.095“.
    static func number(_ value: Double) -> String {
        number(Int(value.rounded()))
    }

    /// Kommazahl mit fester Stellenzahl: 80,6.
    static func decimal(_ value: Double, digits: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).locale(locale))
    }

    /// Kommazahl mit höchstens `digits` Stellen: 1,5 / 2 / 0,25.
    static func decimal(_ value: Double, upTo digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(0 ... digits)).locale(locale))
    }

    static func kcal(_ value: Int) -> String { "\(number(value)) kcal" }
    static func kcal(_ value: Double) -> String { "\(number(value)) kcal" }

    /// Wasser: immer Milliliter mit Tausenderpunkt („2.500 ml“).
    static func water(_ milliliters: Int) -> String { "\(number(milliliters)) ml" }
    static func water(_ milliliters: Double) -> String { "\(number(milliliters)) ml" }

    /// Gramm ohne Nachkommastelle („42 g“).
    static func grams(_ value: Double) -> String { "\(number(value)) g" }

    /// Kilogramm mit einer Nachkommastelle („80,6 kg“).
    static func kilograms(_ value: Double) -> String { "\(decimal(value)) kg" }
}

// MARK: - Karte

extension View {
    /// Nur der Kartenhintergrund, wenn der Inhalt eigene Abstände mitbringt.
    func vitaCardBackground() -> some View {
        background(
            VitaPalette.card,
            in: RoundedRectangle(cornerRadius: VitaMetrics.cardRadius, style: .continuous)
        )
    }

    /// Ruhige Karte ohne Rahmen und Schatten für alle Seiten.
    func vitaCard(padding: CGFloat = VitaMetrics.cardPadding) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .vitaCardBackground()
    }

    /// Einheitliche Liste mit Karten-Abschnitten: gruppiert, ruhige Abstände,
    /// wenig Luft unter Umschalter oder Tagesstreifen.
    func vitaList() -> some View {
        listStyle(.insetGrouped)
            .listSectionSpacing(VitaSpacing.large)
            .contentMargins(.top, VitaSpacing.belowHeader, for: .scrollContent)
    }
}

/// Karte als eigener Baustein, wenn kein Modifier passt.
struct VitaCard<Content: View>: View {
    var padding: CGFloat = VitaMetrics.cardPadding
    @ViewBuilder var content: Content

    var body: some View {
        content.vitaCard(padding: padding)
    }
}

// MARK: - Knöpfe

/// Gefüllter Hauptknopf im Systemstil, aber mit lesbarer Schrift auf jeder
/// Akzentfarbe (Weiß auf Türkis oder Gelb wäre unter 3:1).
struct VitaProminentButtonStyle: PrimitiveButtonStyle {
    /// Füllfarbe; ohne Angabe die Akzentfarbe des Profils.
    var tint: Color?

    func makeBody(configuration: Configuration) -> some View {
        VitaProminentButton(configuration: configuration, tint: tint)
    }

    private struct VitaProminentButton: View {
        let configuration: Configuration
        let tint: Color?
        @Environment(\.elyraAccentColor) private var accentColor

        var body: some View {
            let fill = tint ?? accentColor
            Button(role: configuration.role, action: configuration.trigger) {
                configuration.label
                    .foregroundStyle(fill.vitaOnColor)
            }
            .buttonStyle(.borderedProminent)
            .tint(fill)
        }
    }
}

extension PrimitiveButtonStyle where Self == VitaProminentButtonStyle {
    /// Hauptknopf in der Akzentfarbe des Profils.
    static var vitaProminent: VitaProminentButtonStyle { VitaProminentButtonStyle() }

    /// Hauptknopf in einer festen Farbe, z. B. `VitaPalette.habits`.
    static func vitaProminent(tint: Color) -> VitaProminentButtonStyle {
        VitaProminentButtonStyle(tint: tint)
    }
}

// MARK: - Chip

/// Auswahl-Kapsel (Filter, Rezeptbücher). Ausgewählt in der Akzentfarbe mit
/// lesbarer Schrift, sonst neutral.
struct VitaChip: View {
    let title: String
    var systemImage: String?
    let isSelected: Bool
    var tint: Color?
    @Environment(\.elyraAccentColor) private var accentColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let fill = tint ?? accentColor
        HStack(spacing: VitaSpacing.xSmall) {
            if let systemImage {
                Image(systemName: systemImage)
            }
            Text(title)
        }
        .font(.subheadline.weight(.semibold))
        // Bei sehr großer Schrift lieber zweizeilig als abgeschnitten.
        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
        .foregroundStyle(isSelected ? fill.vitaOnColor : Color.primary)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            isSelected ? AnyShapeStyle(fill) : AnyShapeStyle(Color.secondary.opacity(0.12)),
            in: Capsule()
        )
        .contentShape(Capsule())
        .animation(.snappy, value: isSelected)
    }
}

// MARK: - Fließlayout

/// Reiht Chips nebeneinander und bricht in die nächste Zeile um, sobald der
/// Platz nicht reicht (z. B. Mengenknöpfe). Jeder Chip behält seine Breite.
struct VitaFlowLayout: Layout {
    var spacing: CGFloat = VitaSpacing.small

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.init(width: bounds.width, height: nil))
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    proposal: .init(width: min(size.width, bounds.width), height: size.height)
                )
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.init(width: width, height: nil))
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty {
            rows.append(current)
        }
        return rows
    }
}

// MARK: - Symbolkachel

/// Farbige Kachel mit weißem Symbol (Bereichszeichen wie in Einstellungen).
/// Die Fläche ist bei hellen Farben leicht abgedunkelt (`vitaSymbolFill`).
/// Wächst mit der Schrift, aber höchstens auf das 1,6-Fache.
struct VitaIconTile: View {
    let systemImage: String
    let color: Color
    @ScaledMetric private var size: CGFloat

    init(systemImage: String, color: Color, size: CGFloat = 32) {
        self.systemImage = systemImage
        self.color = color
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    var body: some View {
        let side = min(size, 56)
        Image(systemName: systemImage)
            .resizable()
            .scaledToFit()
            .fontWeight(.semibold)
            .padding(side * 0.24)
            .frame(width: side, height: side)
            .foregroundStyle(.white)
            .background(color.vitaSymbolFill.gradient, in: RoundedRectangle(cornerRadius: side * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Ruhige Variante: Symbol in der Farbe auf zartem Kreis (Listenzeilen).
/// Wächst mit der Schrift, höchstens auf das 1,6-Fache.
struct VitaSymbolBadge: View {
    let systemImage: String
    let color: Color
    private let baseSize: CGFloat
    @ScaledMetric private var size: CGFloat

    init(systemImage: String, color: Color, size: CGFloat = 32) {
        self.systemImage = systemImage
        self.color = color
        baseSize = size
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    var body: some View {
        let side = min(size, baseSize * 1.6)
        Image(systemName: systemImage)
            .font(.body)
            .foregroundStyle(color)
            .frame(width: side, height: side)
            .background(color.opacity(0.14), in: Circle())
            .accessibilityHidden(true)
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

/// Runder Haken zum Abhaken mit 44-pt-Tippfläche.
struct VitaCheckmark: View {
    let isDone: Bool
    var tint: Color?
    @Environment(\.elyraAccentColor) private var accentColor

    var body: some View {
        Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
            .font(.title2)
            .foregroundStyle(isDone ? (tint ?? accentColor) : Color.secondary.opacity(0.6))
            .vitaCheck(isOn: isDone)
            .frame(minWidth: 44, minHeight: 44)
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

/// Kopf eines Kartenabschnitts: optional Symbolkachel, Titel links, Detail rechts.
struct VitaSectionHeader: View {
    let title: String
    var detail: String?
    var systemImage: String?
    var color: Color = .secondary

    var body: some View {
        // Passt beides nicht in eine Zeile (große Schrift), steht das Detail
        // unter dem Titel, statt Wörter wie „Gewohn-heiten“ zu trennen.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: VitaSpacing.medium) {
                titleLabel
                Spacer(minLength: VitaSpacing.small)
                detailText
            }
            .lineLimit(1)
            VStack(alignment: .leading, spacing: VitaSpacing.xxSmall) {
                titleLabel
                detailText
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var titleLabel: some View {
        HStack(spacing: VitaSpacing.medium) {
            if let systemImage {
                VitaIconTile(systemImage: systemImage, color: color)
            }
            Text(title).font(.vitaCardTitle)
        }
    }

    @ViewBuilder
    private var detailText: some View {
        if let detail {
            Text(detail)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
                .animation(.smooth, value: detail)
        }
    }
}

// MARK: - Fortschrittsring

/// Kalorienring mit Prozentangabe. Größe und Schrift wachsen mit, bleiben aber begrenzt.
struct VitaRing: View {
    let progress: Double
    let color: Color
    @ScaledMetric(relativeTo: .headline) private var size: CGFloat = 84
    @ScaledMetric(relativeTo: .headline) private var lineWidth: CGFloat = 9

    var body: some View {
        let side = min(size, 130)
        ZStack {
            Circle().stroke(color.opacity(0.18), lineWidth: min(lineWidth, 14))
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(color.gradient, style: StrokeStyle(lineWidth: min(lineWidth, 14), lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.smooth, value: progress)
            Text(progress, format: .percent.precision(.fractionLength(0)).locale(VitaFormat.locale))
                .font(.headline.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, min(lineWidth, 14))
                .contentTransition(.numericText(value: progress))
                .animation(.smooth, value: progress)
        }
        .frame(width: side, height: side)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Kalorienziel")
        .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
    }
}

// MARK: - Makro-Balken

/// Nährwert mit Punkt, Balken und Menge („Eiweiß · 42 / 140 g“). Der Name
/// bricht nicht um, sondern verkleinert sich minimal.
///
/// Ohne Ziel kann `share` (0…1) den Balken füllen, z. B. den Anteil an der
/// gegessenen Energie; die Menge zeigt dann „42 g · 30 %“.
struct VitaMacroBar: View {
    let title: String
    let value: Double
    var goal: Double?
    var share: Double?
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: VitaSpacing.xSmall) {
            HStack(spacing: VitaSpacing.xxSmall) {
                Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            SwiftUI.ProgressView(value: progress)
                .tint(color)
            Text(amountText)
                .font(.vitaCaption)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(amountText)
    }

    private var progress: Double {
        if let goal, goal > 0 { return min(value / goal, 1) }
        if let share { return min(max(share, 0), 1) }
        return 0
    }

    private var amountText: String {
        if let goal, goal > 0 {
            return "\(VitaFormat.number(value)) / \(VitaFormat.grams(goal))"
        }
        if let share {
            return "\(VitaFormat.grams(value)) · \(VitaFormat.number(min(max(share, 0), 1) * 100)) %"
        }
        return VitaFormat.grams(value)
    }
}

// MARK: - Mini-Diagramm

/// Kleiner Verlauf ohne Achsen (Gewicht auf Heute). Beschnitten, damit die
/// Fläche nicht über den Kartenrand malt.
struct VitaSparkline: View {
    let values: [Double]
    let color: Color

    var body: some View {
        let low = (values.min() ?? 0) - 1
        let high = (values.max() ?? 1) + 1
        Chart {
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                AreaMark(
                    x: .value("Tag", index),
                    yStart: .value("Min", low),
                    yEnd: .value("Wert", value)
                )
                .interpolationMethod(.catmullRom)
                .foregroundStyle(LinearGradient(colors: [color.opacity(0.3), .clear], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Tag", index), y: .value("Wert", value))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(color)
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: low ... high)
        .chartPlotStyle { $0.clipped() }
        .clipped()
        .accessibilityHidden(true)
    }
}
