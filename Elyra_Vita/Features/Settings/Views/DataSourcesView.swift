import SwiftUI

// MARK: - DataSourcesView

/// Namensnennung und Lizenzen der Lebensmitteldaten.
struct DataSourcesView: View {
    private static let blsURL = "https://blsdb.de"
    private static let blsLicenseURL = "https://creativecommons.org/licenses/by/4.0/deed.de"
    private static let openFoodFactsURL = "https://de.openfoodfacts.org"
    private static let openDatabaseLicenseURL = "https://opendatacommons.org/licenses/odbl/1-0/"

    var body: some View {
        List {
            Section {
                Text(
                    "Max Rubner-Institut (2025): Bundeslebensmittelschlüssel (BLS), Version 4.0 — "
                        + "Deutsche Nährstoffdatenbank. Karlsruhe. DOI: 10.25826/Data20251217-134202-0"
                )
                .textSelection(.enabled)
                .accessibilityIdentifier("dataSources.bls")
                link("Lizenz CC BY 4.0", Self.blsLicenseURL)
                link("blsdb.de", Self.blsURL)
            } header: {
                Text("Grundnahrungsmittel")
            } footer: {
                Text(
                    "Die Daten wurden für diese App aufbereitet und gekürzt: Code, Name und 8 Nährwerte, "
                        + "auf 2 Nachkommastellen gerundet, Spuren als 0. Bei Getränken gelten die Werte "
                        + "je 100 g auch für 100 ml."
                )
            }

            Section {
                link("Open Food Facts", Self.openFoodFactsURL)
                link("Open Database License (ODbL)", Self.openDatabaseLicenseURL)
            } header: {
                Text("Markenprodukte")
            } footer: {
                Text("Barcode-Scan und Online-Suche nutzen die freie Datenbank Open Food Facts.")
            }
        }
        .vitaList()
        .navigationTitle("Datenquellen")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func link(_ title: String, _ address: String) -> some View {
        if let url = URL(string: address) {
            Link(title, destination: url)
        }
    }
}
