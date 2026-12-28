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
}
