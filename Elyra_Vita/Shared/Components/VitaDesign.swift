import SwiftUI
import UIKit

// MARK: - VitaBrand

/// Die Hausfarbe von Elyra Vita; im dunklen Modus heller, damit sie lesbar bleibt.
enum VitaBrand {
    static var color: Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0x1F / 255, green: 0xA6 / 255, blue: 0xA9 / 255, alpha: 1)
                : UIColor(red: 0x0A / 255, green: 0x8A / 255, blue: 0x8D / 255, alpha: 1)
        })
    }
}

// MARK: - Karte

extension View {
    /// Ruhige Karte ohne Rahmen für die neu gestalteten Seiten.
    func vitaCard() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
    }
}

// MARK: - Fortschrittsring

struct VitaRing: View {
    let progress: Double
    let color: Color

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.18), lineWidth: 9)
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(color, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(progress, format: .percent.precision(.fractionLength(0)))
                .font(.headline)
        }
        .frame(width: 84, height: 84)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Kalorienziel")
        .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
    }
}
