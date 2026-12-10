import PasukiUI
import SwiftUI

extension ContentView {
    /// Die Toolbar wird je nach aktivem Tab angepasst.
    @ToolbarContentBuilder
    var sharedToolbar: some ToolbarContent {
        if selectedSection == .planning {
            ToolbarItem(placement: .principal) {
                Text("Planung").font(.headline)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: addPlanningItem) {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(planningAddTitle)
            }
        } else {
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
    }

    var planningAddTitle: String {
        switch selectedPlanningArea {
        case .habits: "Neue Gewohnheit"
        case .shopping: "Neue Einkaufsliste"
        case .todos: "Neue To-do-Liste"
        }
    }

    func addPlanningItem() {
        switch selectedPlanningArea {
        case .habits: showingNewHabit = true
        case .shopping: showingNewShoppingList = true
        case .todos: showingNewTodoList = true
        }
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
