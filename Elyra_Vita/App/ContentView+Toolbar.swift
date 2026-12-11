import PasukiUI
import SwiftUI

extension ContentView {
    /// Toolbar für Heute und Ernährung: Profil, Tagesnavigation, Plus-Menü.
    @ToolbarContentBuilder
    func dayToolbar(menuActions: [SharedToolbarAction], screenTitle: String? = nil) -> some ToolbarContent {
        SharedToolbar(
            title: dateTitle,
            screenTitle: screenTitle,
            onPrevious: { moveSelectedDate(by: -1) },
            onSelectDate: { showingDatePicker = true },
            onNext: { moveSelectedDate(by: 1) },
            menuActions: menuActions,
            onMenuAction: { action in
                handleToolbarAction(action)
            },
            onSettings: { showingSettings = true }
        )
    }

    /// Profil und Einstellungen: auf jedem Tab links, wie auf Heute und Ernährung.
    @ToolbarContentBuilder
    var profileToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { showingSettings = true } label: {
                Image(systemName: "person.crop.circle")
            }
            .accessibilityLabel("Profil und Einstellungen")
        }
    }

    /// Toolbar der Planung mit Titel und Plus.
    @ToolbarContentBuilder
    var planningToolbar: some ToolbarContent {
        profileToolbar
        ToolbarItem(placement: .topBarTrailing) {
            Button(action: addPlanningItem) {
                Image(systemName: "plus")
            }
            .accessibilityLabel(planningAddTitle)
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
