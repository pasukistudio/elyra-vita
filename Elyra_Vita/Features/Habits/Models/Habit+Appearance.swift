import SwiftUI

// MARK: - Habit

extension Habit {
    /// Gewählte Farbe oder Grün.
    var displayColor: Color {
        colorName.isEmpty ? VitaPalette.habits : HabitColor.resolved(colorName).color
    }

    /// Gewähltes Symbol oder Symbol nach Tageszeit.
    var displaySymbol: String {
        HabitProgress.symbol(for: self)
    }
}
