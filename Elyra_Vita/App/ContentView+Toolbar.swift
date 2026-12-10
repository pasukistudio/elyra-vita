import PasukiUI
import SwiftUI

extension ContentView {
    /// Die Toolbar wird je nach aktivem Tab angepasst.
    @ToolbarContentBuilder
    var sharedToolbar: some ToolbarContent {
        SharedToolbar(
            title: dateTitle,
            onPrevious: { moveSelectedDate(by: -1) },
            onSelectDate: { showingDatePicker = true },
            onNext: { moveSelectedDate(by: 1) },
            menuActions: selectedSection == .overview
                ? SharedToolbarAction.overview
                : SharedToolbarAction.nutrition,
            onMenuAction: { action in
                handleToolbarAction(action)
            },
            onSettings: { showingSettings = true },
            isVisible: selectedSection == .overview || selectedSection == .nutrition
        )
    }

    /// Führt die Aktionen der gemeinsamen Toolbar aus.
    func handleToolbarAction(_ action: SharedToolbarAction) {
        switch action {
        case .water:
            showingAddWater = true
        case .weight:
            showingAddWeight = true
        case .meal, .snack:
            nutritionRequest = NutritionRequest(mealType: .suggested(), scan: false)
        case .breakfast:
            nutritionRequest = NutritionRequest(mealType: .breakfast, scan: false)
        case .lunch:
            nutritionRequest = NutritionRequest(mealType: .lunch, scan: false)
        case .dinner:
            nutritionRequest = NutritionRequest(mealType: .dinner, scan: false)
        }
    }
}
