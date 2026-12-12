enum RecipeSort: String, CaseIterable, Identifiable {
    case recent
    case title
    case time
    case calories

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .recent: "Zuletzt geändert"
        case .title: "Alphabetisch"
        case .time: "Kürzeste Zeit"
        case .calories: "Wenigste Kalorien"
        }
    }

    /// Kurzform für den Knopf über dem Raster.
    var shortTitle: String {
        switch self {
        case .recent: "Neueste"
        case .title: "Name"
        case .time: "Zeit"
        case .calories: "Kalorien"
        }
    }
}
