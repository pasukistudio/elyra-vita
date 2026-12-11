import PasukiUI
import SwiftData
import SwiftUI

struct CookingModeView: View {
    @Environment(\.elyraAccentColor) var accentColor
    @Environment(\.dismiss) var dismiss
    @Environment(\.modelContext) var modelContext
    let recipe: Recipe
    let ingredients: [RecipeIngredient]
    let steps: [RecipeStep]
    @State var currentStep = 0
    @State var remainingSeconds = 0
    @State var timerRunning = false
    @State var timerEndDate: Date?
    @Environment(\.scenePhase) private var scenePhase
    @State var customTimerSheetPresented = false
    @State var scannerPresented = false
    @State var scannedProducts: [ScannedCookingProduct] = []
    @State var scanMessage: String?
    @State var confirmsDiscardScans = false
    @State var completionSheetPresented = false
    @State var checkedIngredientIDs = Set<UUID>()
    /// Scanner und Zutaten sind eingeklappt, damit der aktuelle Schritt ohne Scrollen sichtbar bleibt.
    @State var helpersExpanded = false

    /// Gescannte Produkte, die noch nicht als gegessen eingetragen sind.
    var hasUnloggedScans: Bool {
        scannedProducts.contains { !$0.isLogged }
    }

    func closeCooking() {
        if hasUnloggedScans { confirmsDiscardScans = true } else { dismiss() }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    Text(recipe.title).font(.title2.weight(.bold)).multilineTextAlignment(.center)
                    SwiftUI.ProgressView(value: Double(safeStep + 1), total: Double(max(steps.count, 1)))
                        .tint(accentColor)
                    if steps.isEmpty {
                        Text("Keine Zubereitungsschritte vorhanden.").foregroundStyle(.secondary)
                    } else {
                        Text("Schritt \(safeStep + 1) von \(steps.count)")
                            .font(.headline).foregroundStyle(.secondary)
                        Text(steps.sorted { $0.position < $1.position }[safeStep].instruction)
                            .font(.title3).multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity)
                        if remainingSeconds > 0 {
                            Text(timerText)
                                .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                                .monospacedDigit()
                        }
                        HStack(spacing: 12) {
                            Button {
                                currentStep = max(0, safeStep - 1)
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            } label: {
                                Text("Zurück").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.extraLarge)
                            .disabled(safeStep == 0)
                            Button {
                                if safeStep == steps.count - 1 {
                                    closeCooking()
                                } else {
                                    currentStep = safeStep + 1
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                }
                            } label: {
                                Text(safeStep == steps.count - 1 ? "Fertig" : "Weiter").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.vitaProminent(tint: accentColor))
                            .controlSize(.extraLarge)
                        }
                        if timerRunning {
                            Button("Schritt-Timer stoppen") { stopTimer() }
                                .foregroundStyle(.red)
                        } else if currentStepDuration > 0 {
                            Button("Schritt-Timer starten (\(currentStepDuration / 60) Min.)") {
                                startTimer(seconds: currentStepDuration)
                            }
                        } else {
                            Button("Eigenen Timer für diesen Schritt einstellen") {
                                customTimerSheetPresented = true
                            }
                        }
                        Button("Kochen abschließen") { completionSheetPresented = true }
                            .buttonStyle(.vitaProminent(tint: VitaPalette.habits))
                    }
                    DisclosureGroup("Scanner und Zutaten", isExpanded: $helpersExpanded) {
                        VStack(spacing: 24) {
                    HStack {
                        Button { scannerPresented = true } label: {
                            Label("Produkt scannen", systemImage: "barcode.viewfinder")
                        }
                        .buttonStyle(.vitaProminent(tint: accentColor))
                        Spacer()
                        Text("\(scannedProducts.count) erfasst")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }

                    if !scannedProducts.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Verwendete Produkte").font(.headline)
                            ForEach($scannedProducts) { $product in
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(product.food.name).font(.subheadline.weight(.semibold))
                                        if ingredients.isEmpty {
                                            Text("Keine Rezeptzutaten vorhanden")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        } else {
                                            Picker("Rezeptzutat", selection: $product.matchedIngredient) {
                                                Text("Nicht zugeordnet").tag("")
                                                ForEach(
                                                    ingredients.sorted { $0.position < $1.position }
                                                ) { ingredient in
                                                    Text(ingredient.name).tag(ingredient.name)
                                                }
                                            }
                                            .font(.caption)
                                            .tint(product.matchedIngredient.isEmpty ? .orange : .secondary)
                                        }
                                    }
                                    Spacer()
                                    TextField("Menge", text: $product.amountText)
                                        .keyboardType(.decimalPad)
                                        .multilineTextAlignment(.trailing)
                                        .frame(width: 58)
                                    Text(product.unit).foregroundStyle(.secondary)
                                    if product.isLogged {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.green)
                                            .accessibilityLabel("Eingetragen")
                                    }
                                }
                                .disabled(product.isLogged)
                            }
                            Button("Alle als gegessen eintragen") { saveScannedProducts() }
                                .buttonStyle(.bordered)
                                .disabled(scannedProducts.allSatisfy(\.isLogged))
                        }
                        .padding(14)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
                    }

                    if !ingredients.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Zutaten").font(.headline)
                                Spacer()
                                Text("\(checkedIngredientIDs.count)/\(ingredients.count)")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            ForEach(ingredients.sorted { $0.position < $1.position }) { ingredient in
                                Button {
                                    if checkedIngredientIDs.contains(ingredient.id) {
                                        checkedIngredientIDs.remove(ingredient.id)
                                    } else {
                                        checkedIngredientIDs.insert(ingredient.id)
                                    }
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(
                                            systemName: checkedIngredientIDs.contains(ingredient.id)
                                                ? "checkmark.circle.fill" : "circle"
                                        )
                                        .foregroundStyle(
                                            checkedIngredientIDs.contains(ingredient.id) ? .green : .secondary
                                        )
                                        Text(
                                            [ingredient.amount, ingredient.unit, ingredient.name]
                                                .filter { !$0.isEmpty }
                                                .joined(separator: " ")
                                        )
                                        .strikethrough(checkedIngredientIDs.contains(ingredient.id))
                                        .foregroundStyle(.primary)
                                        .fixedSize(horizontal: false, vertical: true)
                                        Spacer()
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(14)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
                    }
                        }
                        .padding(.top, 12)
                    }
                }
                .padding(24)
            }
            .scrollIndicators(.hidden)
            .navigationTitle("Kochmodus")
            // Beim Kochen soll der Bildschirm nicht ausgehen.
            .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Schließen") { closeCooking() } } }
            .interactiveDismissDisabled(hasUnloggedScans)
            .confirmationDialog("Gescannte Produkte verwerfen?", isPresented: $confirmsDiscardScans, titleVisibility: .visible) {
                Button("Verwerfen", role: .destructive) { dismiss() }
                Button("Weiter kochen", role: .cancel) {}
            } message: {
                Text("Du hast Produkte gescannt, aber noch nicht als gegessen eingetragen.")
            }
            .fullScreenCover(isPresented: $scannerPresented) {
                BarcodeScannerScreen(
                    onBarcode: { barcode in
                        scannerPresented = false
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(350))
                            await loadProduct(barcode: barcode)
                        }
                    },
                    onUnavailable: {
                        scannerPresented = false
                        scanMessage = BarcodeScannerMessage.unavailable
                    }
                )
            }
            .alert("Produkt scannen", isPresented: scanMessagePresented) {
                Button("OK", role: .cancel) { scanMessage = nil }
            } message: {
                Text(scanMessage ?? "")
            }
            .sheet(isPresented: $completionSheetPresented) {
                CookingCompletionSheet(
                    defaultServings: recipe.servings,
                    loggedScanCount: scannedProducts.filter(\.isLogged).count
                ) { portions in
                    finishCooking(portions: portions)
                }
                .presentationDetents([.medium])
            }
            .sheet(isPresented: $customTimerSheetPresented) {
                CustomStepTimerSheet { seconds in
                    startTimer(seconds: seconds)
                }
                .presentationDetents([.medium])
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    refreshTimer()
                }
            }
            .onDisappear { cancelTimerNotification() }
            .task(id: timerRunning) {
                guard timerRunning else { return }
                while timerRunning {
                    try? await Task.sleep(for: .seconds(1))
                    refreshTimer()
                }
            }
        }
    }
}
