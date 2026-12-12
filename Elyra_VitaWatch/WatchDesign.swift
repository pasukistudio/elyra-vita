import SwiftUI
import UIKit

// Bausteine im Stil des iPhones (Optik 2.0). Die Uhr ist immer dunkel.

enum WatchDesign {
    static let cardRadius: CGFloat = 20
    /// Ruhige Kartenfläche ohne Rand und Schatten.
    static let card = Color(white: 0.13)
}

extension Color {
    /// Fläche für weiße Symbole: nur so weit abgedunkelt, dass Weiß darauf 3:1 erreicht.
    var watchSymbolFill: Color {
        Color(uiColor: VitaContrast.readable(UIColor(self), on: .white, minimum: 3))
    }

    /// Dunkle Gewohnheitsfarben (Marine, Braun, Oliv) als Linie auf Schwarz aufgehellt.
    var watchReadable: Color {
        Color(uiColor: VitaContrast.readable(UIColor(self), on: .black, minimum: 4.5))
    }
}

extension View {
    /// Zeile einer Liste als Karte.
    func watchCard() -> some View {
        listRowBackground(
            RoundedRectangle(cornerRadius: WatchDesign.cardRadius, style: .continuous)
                .fill(WatchDesign.card)
        )
    }
}

/// Farbige Kachel mit weißem Symbol, wie `VitaIconTile` auf dem iPhone.
struct WatchIconTile: View {
    let systemImage: String
    let color: Color
    @ScaledMetric private var size: CGFloat

    init(systemImage: String, color: Color, size: CGFloat = 28) {
        self.systemImage = systemImage
        self.color = color
        _size = ScaledMetric(wrappedValue: size, relativeTo: .headline)
    }

    var body: some View {
        let side = min(size, 36)
        Image(systemName: systemImage)
            .resizable()
            .scaledToFit()
            .fontWeight(.semibold)
            .padding(side * 0.22)
            .frame(width: side, height: side)
            .foregroundStyle(.white)
            .background(color.watchSymbolFill.gradient, in: RoundedRectangle(cornerRadius: side * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Fortschrittsring „x von y“.
struct WatchProgressRing: View {
    let done: Int
    let total: Int
    var color: Color = VitaPalette.habits
    var lineWidth: CGFloat = 6

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.22), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: total > 0 ? min(Double(done) / Double(total), 1) : 0)
                .stroke(color.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.smooth, value: done)
        }
        .padding(lineWidth / 2)
        .accessibilityHidden(true)
    }
}

/// Haken rechts in einer Zeile: erledigt in der Akzentfarbe.
struct WatchCheckmark: View {
    let isDone: Bool

    var body: some View {
        Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
            .font(.body)
            .foregroundStyle(isDone ? Color.accentColor : Color.secondary)
            .contentTransition(.symbolEffect(.replace))
    }
}
