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
        guard food.needsDetails, let barcode = food.barcode else {
            selectFood(food)
            return
        }
        isLoadingRemoteFoods = true
        defer { isLoadingRemoteFoods = false }
        do {
            if let loaded = try await OpenFoodFactsService().product(for: barcode) {
                selectFood(loaded)
            } else {
                errorMessage = "Dieses Produkt wurde nicht gefunden."
            }
        } catch OpenFoodFactsError.missingNutritionData(let product) {
            incompleteProduct = product
        } catch {
            if OpenFoodFactsService.isCancellation(error) { return }
            errorMessage = error.localizedDescription
        }
    }

    func loadBarcode(_ barcode: String) async {
        isLoadingBarcode = true
        defer { isLoadingBarcode = false }
        // Ein früher selbst angelegtes Lebensmittel mit diesem Barcode zuerst verwenden.
        if let known = customFoods.first(where: { !$0.barcode.isEmpty && $0.barcode == barcode }) {
            selectFood(known.nutritionFood)
            return
        }
        do {
            guard let food = try await OpenFoodFactsService().product(for: barcode) else {
                // Unbekannter Barcode: erst erklären, dann (nach Bestätigung) anlegen lassen.
                unknownBarcode = barcode
                return
            }

            customFoodSheetPresented = false
            selectFood(food)
        } catch OpenFoodFactsError.missingNutritionData(let product) {
            // Statt einer Sackgasse: Name, Marke und Barcode fürs Anlegen übernehmen.
            incompleteProduct = product
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
