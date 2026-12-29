import SwiftUI

// MARK: - VitaTugOfWar

/// Punktestand zu zweit wie beim Tauziehen: Die Marke steht bei Gleichstand in
/// der Mitte und wandert zur Person, die vorn liegt. Links Du, rechts die andere.
struct VitaTugOfWar: View {
    let mine: Int
    let theirs: Int
    let otherName: String
    var otherTone: VitaTone = .berry
    /// Bahn; ohne Angabe zart in beiden Personenfarben. Auf einer Kopfkarte `VitaPalette.card`.
    var track: Color?
    @ScaledMetric(relativeTo: .subheadline) private var scale = 1.0

    /// Wie weit die Marke aus der Mitte rückt: -1 ganz links (Du vorn), +1 ganz
    /// rechts. Schon ein Punkt ist deutlich zu sehen, ab 15 Punkten steht sie am Rand.
    static func position(mine: Int, theirs: Int) -> Double {
        let lead = mine - theirs
        guard lead != 0 else { return 0 }
        let distance = 0.34 + 0.66 * min(1, Double(abs(lead) - 1) / 14)
        return lead > 0 ? -distance : distance
    }

    static func spoken(mine: Int, theirs: Int, otherName: String) -> String {
        let lead = mine - theirs
        guard lead != 0 else { return "Gleichstand" }
        return "\(lead > 0 ? "Du liegst" : "\(otherName) liegt") mit \(points(abs(lead))) vorn"
    }

    private static func points(_ count: Int) -> String {
        count == 1 ? "1 Punkt" : "\(count) Punkten"
    }

    var body: some View {
        let lead = mine - theirs
        let leader = lead >= 0 ? VitaTone.petrol : otherTone
        let factor = min(scale, 1.4)
        let markSize = CGSize(width: 46 * factor, height: 26 * factor)
        GeometryReader { geometry in
            let half = geometry.size.width / 2
            let shift = (half - markSize.width / 2) * Self.position(mine: mine, theirs: theirs)
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    Rectangle().fill(track ?? VitaTone.petrol.field)
                    Rectangle().fill(track ?? otherTone.field)
                }
                .frame(height: 12)
                .clipShape(Capsule())
                // Vorsprung von der Mitte bis zur Marke
                Rectangle()
                    .fill(leader.solid)
                    .frame(width: abs(shift), height: 12)
                    .offset(x: min(half, half + shift))
                Capsule()
                    .fill(VitaPalette.quietText)
                    .frame(width: 2, height: 20)
                    .offset(x: half - 1)
                Text(lead == 0 ? "=" : "+\(abs(lead))")
                    .font(.system(size: 15 * factor, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: markSize.width, height: markSize.height)
                    .background(lead == 0 ? Color(light: 0x56646A, dark: 0x56646A) : leader.solid, in: Capsule())
                    .offset(x: half + shift - markSize.width / 2)
            }
            .frame(height: markSize.height)
        }
        .frame(height: markSize.height)
        .animation(.snappy, value: lead)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(mine: mine, theirs: theirs, otherName: otherName))
    }
}

// MARK: - VitaPersonBadge

/// Kreis einer Person: ihre Farbe und der Anfangsbuchstabe.
struct VitaPersonBadge: View {
    let name: String
    /// Aus `VitaPersonColor`; nil für ehemalige Mitglieder.
    let tone: VitaTone?
    var size: CGFloat = 44
    @ScaledMetric(relativeTo: .body) private var scale = 1.0

    var body: some View {
        let side = size * min(scale, 1.4)
        Text(name.prefix(1))
            .font(.system(size: side * 0.46, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(tone?.solid ?? Color(light: 0x56646A, dark: 0x56646A), in: Circle())
            .accessibilityHidden(true)
    }
}

#Preview("Tauziehen") {
    VStack(spacing: 24) {
        VitaTugOfWar(mine: 64, theirs: 61, otherName: "Anna")
        VitaTugOfWar(mine: 12, theirs: 12, otherName: "Anna")
        VitaTugOfWar(mine: 3, theirs: 30, otherName: "Anna")
        HStack {
            VitaPersonBadge(name: "Du", tone: .petrol)
            VitaPersonBadge(name: "Anna", tone: .berry)
        }
    }
    .padding()
}
