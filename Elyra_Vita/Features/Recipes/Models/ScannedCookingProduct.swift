import Foundation

struct ScannedCookingProduct: Identifiable {
    let id = UUID()
    let food: NutritionFood
    var matchedIngredient: String
    var amountText = "100"
    /// Bereits als gegessen eingetragen; wird nicht noch einmal gebucht.
    var isLogged = false
    var unit: String {
        food.unit
    }
}
