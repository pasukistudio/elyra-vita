import Foundation

extension AddNutritionEntryView {
    /// Sucht erst nach einer kurzen Eingabepause, damit nicht jeder Tastendruck
    /// eine Netzwerkanfrage auslöst. Der lokale Katalog bleibt sofort sichtbar.
    func searchRemoteFoods() async {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2, selectedFood == nil, foodFilter == .all else {
            remoteFoods = []
            return
        }

        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }

        isLoadingRemoteFoods = true
        defer { isLoadingRemoteFoods = false }

        do {
            remoteFoods = try await OpenFoodFactsService().search(query)
        } catch {
            // Weitertippen bricht die alte Suche ab; das ist kein Fehler.
            if OpenFoodFactsService.isCancellation(error) || Task.isCancelled { return }
            remoteFoods = []
            errorMessage = "Die Online-Lebensmittelsuche ist momentan nicht erreichbar. "
                + "Lokale Lebensmittel kannst du weiterhin verwenden."
        }
    }

    /// Wählt ein Lebensmittel aus der Liste. Treffer der Onlinesuche laden ihre
    /// Nährwerte erst jetzt, damit die Suche selbst schnell und sparsam bleibt.
    func choose(_ food: NutritionFood) async {
        if let loaded = await withDetails(food) {
            selectFood(loaded)
        }
    }

    /// Liefert das Lebensmittel mit Nährwerten; `nil`, wenn sie nicht zu bekommen sind.
    func withDetails(_ food: NutritionFood) async -> NutritionFood? {
        guard food.needsDetails, let barcode = food.barcode else {
            return food
        }
        isLoadingRemoteFoods = true
        defer { isLoadingRemoteFoods = false }
        do {
            if let loaded = try await FoodProductLookup().product(for: barcode) {
                return loaded
            }
            errorMessage = "Dieses Produkt wurde nicht gefunden."
        } catch OpenFoodFactsError.missingNutritionData(let product) {
            incompleteProduct = product
        } catch {
            if !OpenFoodFactsService.isCancellation(error) {
                errorMessage = error.localizedDescription
            }
        }
        return nil
    }

    /// Übernimmt das Ergebnis des Scanners: Produkt auswählen oder, wenn es
    /// unbekannt ist beziehungsweise keine Nährwerte hat, das Anlegen öffnen.
    func handleScan(_ outcome: FoodScanOutcome) {
        switch outcome {
        case let .food(food):
            customFoodSheetPresented = false
            selectFood(food)
        case let .unknown(barcode):
            customFoodBarcode = barcode
            customFoodPrefill = nil
            customFoodSheetPresented = true
        case let .incomplete(product):
            customFoodBarcode = product.barcode
            customFoodPrefill = product
            customFoodSheetPresented = true
        }
    }
}
