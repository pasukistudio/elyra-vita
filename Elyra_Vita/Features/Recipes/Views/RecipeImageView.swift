import SwiftUI

// MARK: - RecipePhotoReader

/// Lädt das Foto eines Rezepts und gibt es an den Inhalt; nil ohne Adresse,
/// während des Ladens und wenn es nicht zu laden ist.
struct RecipePhotoReader<Content: View>: View {
    let imageURL: String
    @ViewBuilder let content: (Image?) -> Content

    var body: some View {
        if let url = URL(string: imageURL.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme != nil {
            AsyncImage(url: url) { content($0.image) }
        } else {
            content(nil)
        }
    }
}

// MARK: - RecipeImageView

/// Das Foto des Gerichts füllt die Fläche. Ohne Foto: die Farbstimmung mit dem
/// Zeichen auf einem Teller, immer an derselben Stelle.
struct RecipeImageView: View {
    let imageURL: String
    let appearance: RecipeAppearance
    var plate: CGFloat = 76

    var body: some View {
        RecipePhotoReader(imageURL: imageURL) { photo in
            RecipeCover(photo: photo, appearance: appearance, plate: plate)
        }
        .accessibilityHidden(true)
    }
}

/// Fläche mit Foto oder Farbstimmung, füllt den angebotenen Platz.
struct RecipeCover: View {
    let photo: Image?
    let appearance: RecipeAppearance
    /// Durchmesser des Tellers; nil lässt das Zeichen weg.
    var plate: CGFloat? = 76
    var alignment = Alignment.center

    var body: some View {
        if let photo {
            Color.clear
                .overlay { photo.resizable().scaledToFill() }
                .clipped()
        } else {
            appearance.mood.ground.overlay(alignment: alignment) {
                if let plate {
                    RecipeSymbolView(symbol: appearance.symbol, size: plate * 0.46)
                        .foregroundStyle(appearance.mood.symbol)
                        .frame(width: plate, height: plate)
                        .background(Color(light: 0xFFFFFF, dark: 0x000000).opacity(0.34), in: Circle())
                        .padding(alignment == .center ? 0 : 18)
                }
            }
        }
    }
}

// MARK: - RecipeSymbolView

/// Zeichen eines Gerichts oder Rezeptbuchs in der Vordergrundfarbe.
struct RecipeSymbolView: View {
    let symbol: RecipeSymbol
    let size: CGFloat

    var body: some View {
        switch symbol {
        case let .system(name):
            Image(systemName: name)
                .resizable()
                .scaledToFit()
                .frame(width: size * 1.12, height: size)
        case let .bowl(steam):
            RecipeBowl(steam: steam)
                .frame(width: size * 1.12, height: size * 1.12)
        }
    }
}

/// Suppenschüssel, gezeichnet wie ein gefülltes Systemsymbol.
struct RecipeBowl: Shape {
    var steam = true

    func path(in rect: CGRect) -> Path {
        // Ohne Dampf rückt die Schüssel in die Mitte.
        let lift = steam ? 0 : -0.17
        func point(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * (y + lift))
        }
        func area(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> CGRect {
            CGRect(origin: point(x, y), size: CGSize(width: rect.width * width, height: rect.height * height))
        }
        var path = Path(roundedRect: area(0, 0.42, 1, 0.09), cornerRadius: rect.height * 0.045)
        path.move(to: point(0.06, 0.55))
        path.addLine(to: point(0.94, 0.55))
        path.addCurve(to: point(0.66, 0.9), control1: point(0.93, 0.71), control2: point(0.82, 0.85))
        path.addLine(to: point(0.34, 0.9))
        path.addCurve(to: point(0.06, 0.55), control1: point(0.18, 0.85), control2: point(0.07, 0.71))
        path.closeSubpath()
        path.addRoundedRect(
            in: area(0.32, 0.88, 0.36, 0.09),
            cornerSize: CGSize(width: rect.height * 0.03, height: rect.height * 0.03)
        )
        guard steam else { return path }
        for x in [0.32, 0.5, 0.68] {
            var line = Path()
            line.move(to: point(x, 0.32))
            line.addCurve(to: point(x, 0.05), control1: point(x - 0.1, 0.21), control2: point(x + 0.1, 0.16))
            path.addPath(line.strokedPath(StrokeStyle(lineWidth: rect.width * 0.065, lineCap: .round)))
        }
        return path
    }
}

#Preview("Stimmungen") {
    LazyVGrid(columns: [GridItem(), GridItem()]) {
        ForEach(["Möhrensuppe", "Ofengemüse", "Haferbrei", "Lachs", "Hühnersuppe", "Rührei", "Apfelkuchen"], id: \.self) {
            RecipeImageView(imageURL: "", appearance: RecipeAppearance(title: $0)).frame(height: 112)
        }
    }
}
