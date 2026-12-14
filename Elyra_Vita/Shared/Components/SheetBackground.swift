import SwiftUI

extension View {
    /// Deckender Hintergrund für Eingabeblätter: In halber Höhe sind Blätter sonst
    /// durchsichtig, und der Inhalt dahinter stört.
    func vitaSheetBackground() -> some View {
        presentationBackground(Color(.systemGroupedBackground))
    }
}
