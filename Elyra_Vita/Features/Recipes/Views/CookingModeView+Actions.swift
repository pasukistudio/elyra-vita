import SwiftData
import SwiftUI
import UserNotifications

extension CookingModeView {
    var timerText: String {
        String(format: "%02d:%02d", remainingSeconds / 60, remainingSeconds % 60)
    }

    var safeStep: Int {
        Self.clampedStep(currentStep, stepCount: steps.count)
    }

    var currentStepDuration: Int {
        guard !steps.isEmpty else { return 0 }
        return max(0, steps.sorted { $0.position < $1.position }[safeStep].durationSeconds)
    }

    func startTimer(seconds: Int) {
        let duration = max(1, seconds)
        timerEndDate = Date().addingTimeInterval(TimeInterval(duration))
        remainingSeconds = duration
        timerRunning = true
        scheduleTimerNotification(after: duration)
    }

    func stopTimer() {
        timerRunning = false
        remainingSeconds = 0
        timerEndDate = nil
        cancelTimerNotification()
    }

    /// Rechnet die Restzeit aus dem Endzeitpunkt, damit sie auch nach einer
    /// Pause der App stimmt.
    func refreshTimer() {
        guard let end = timerEndDate else { return }
        remainingSeconds = max(0, Int(end.timeIntervalSinceNow.rounded(.up)))
        if remainingSeconds == 0 {
            timerRunning = false
            timerEndDate = nil
        }
    }

    /// Eine Mitteilung meldet das Ende, auch wenn die App im Hintergrund ist.
    private func scheduleTimerNotification(after seconds: Int) {
        let center = UNUserNotificationCenter.current()
        let title = recipe.title
        Task {
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = "Timer abgelaufen"
            content.body = title
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(seconds), repeats: false)
            center.removePendingNotificationRequests(withIdentifiers: [Self.timerNotificationID])
            // Nur planen, wenn der Timer in der Zwischenzeit nicht gestoppt wurde.
            guard timerRunning else { return }
            try? await center.add(UNNotificationRequest(identifier: Self.timerNotificationID, content: content, trigger: trigger))
        }
    }

    func cancelTimerNotification() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.timerNotificationID])
    }

    static var timerNotificationID: String {
        "cooking-timer"
    }

    func handleScan(_ outcome: FoodScanOutcome) {
        switch outcome {
        case let .food(food):
            let match = bestIngredientMatch(for: food)
            if let match {
                checkedIngredientIDs.insert(match.id)
            }
            scannedProducts.append(ScannedCookingProduct(food: food, matchedIngredient: match?.name ?? ""))
            helpersExpanded = true
            scanMessage = match == nil
                ? "\(food.name) wurde erfasst. Bitte ordne das Produkt beim Rezept zu."
                : "\(food.name) wurde \"\(match?.name ?? "")\" zugeordnet."
        case .unknown:
            scanMessage = "Dieses Produkt wurde nicht gefunden."
        case let .incomplete(product):
            let name = product.name.isEmpty ? "Das Produkt" : product.name
            scanMessage = "\(name) hat bei Open Food Facts keine Nährwerte. "
                + "Du kannst es unter Ernährung selbst anlegen."
        }
    }

    func saveScannedProducts() {
        let pending = scannedProducts.filter { !$0.isLogged }
        guard !pending.isEmpty else { return }

        for product in pending {
            let amount = NutritionNumberParser.parse(product.amountText) ?? 100
            let factor = max(amount, 0) / 100
            modelContext.insert(NutritionEntry(
                foodName: product.food.name,
                brand: product.food.brand,
                mealType: .suggested(),
                amount: max(amount, 0),
                unit: product.unit,
                calories: product.food.caloriesPer100 * factor,
                proteinGrams: product.food.proteinPer100 * factor,
                carbohydratesGrams: product.food.carbohydratesPer100 * factor,
                fatGrams: product.food.fatPer100 * factor,
                sugarGrams: product.food.sugarPer100 * factor,
                fiberGrams: product.food.fiberPer100 * factor,
                saturatedFatGrams: product.food.saturatedFatPer100 * factor,
                saltGrams: product.food.saltPer100 * factor,
                date: BookingDay.timestamp(on: bookingDay ?? .now),
                source: product.food.source,
                externalFoodID: product.food.id
            ))
        }
        if PersistenceErrorReporter.save(modelContext, operation: "Gescannte Kochzutaten speichern") {
            for index in scannedProducts.indices {
                scannedProducts[index].isLogged = true
            }
            scanMessage = "\(pending.count) Produkt(e) wurden als gegessen eingetragen."
        }
    }

    /// „Kochen abschließen“ bucht immer das Rezept nach Portionen. Gescannte
    /// Produkte tragen sich über ihre eigene Schaltfläche ein.
    /// `date`: Zeitpunkt der Buchung, wie bei „Gegessen“ im gewählten Tag.
    static func completionEntries(
        recipe: Recipe,
        portions: Double,
        scannedProducts _: [ScannedCookingProduct],
        date: Date = .now
    ) -> [NutritionEntry] {
        let multiplier = max(portions, 0)
        return [NutritionEntry(
            foodName: recipe.title,
            mealType: .suggested(),
            amount: multiplier,
            unit: "portion",
            calories: recipe.caloriesPerServing * multiplier,
            proteinGrams: recipe.proteinPerServing * multiplier,
            carbohydratesGrams: recipe.carbohydratesPerServing * multiplier,
            fatGrams: recipe.fatPerServing * multiplier,
            date: date,
            source: "recipe",
            externalFoodID: recipe.id.uuidString
        )]
    }

    /// Hält den Schrittindex im gültigen Bereich, auch wenn sich die Schritte ändern.
    static func clampedStep(_ step: Int, stepCount: Int) -> Int {
        min(max(step, 0), max(stepCount - 1, 0))
    }

    /// Bucht auf den gewählten Tag wie „Gegessen“ in der Detailansicht und
    /// schließt nur, wenn das Speichern geklappt hat (sonst kommt die Meldung).
    func finishCooking(portions: Double) {
        let date = BookingDay.timestamp(on: bookingDay ?? .now)
        for entry in Self.completionEntries(recipe: recipe, portions: portions, scannedProducts: scannedProducts, date: date) {
            modelContext.insert(entry)
        }
        if PersistenceErrorReporter.save(modelContext, operation: "Rezept kochen abschließen") {
            dismiss()
        }
    }

    private func bestIngredientMatch(for food: NutritionFood) -> RecipeIngredient? {
        let productTokens = meaningfulTokens(food.name)
        return ingredients
            .map { ingredient in
                (ingredient, meaningfulTokens(ingredient.name).intersection(productTokens).count)
            }
            .filter { $0.1 > 0 }
            .max { $0.1 < $1.1 }?.0
    }

    private func meaningfulTokens(_ value: String) -> Set<String> {
        let ignored: Set = ["und", "oder", "mit", "für", "im", "in", "der", "die", "das"]
        return Set(value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .split(whereSeparator: { !$0.isLetter })
            .map(String.init)
            .filter { $0.count > 2 && !ignored.contains($0) })
    }
}
