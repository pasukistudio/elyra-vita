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

    @ScaledMetric(relativeTo: .title) var navigationButtonHeight: CGFloat = 56

    var sortedSteps: [RecipeStep] { steps.sorted { $0.position < $1.position } }
    var isLastStep: Bool { safeStep == steps.count - 1 }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: VitaSpacing.large) {
                        progressHeader
                        Spacer(minLength: 0)
                        if steps.isEmpty {
                            Text("Keine Zubereitungsschritte vorhanden.")
                                .font(.title3)
                                .foregroundStyle(.white.opacity(0.8))
                                .multilineTextAlignment(.center)
                        } else {
                            stepCard
                            timerSection
                        }
                        Spacer(minLength: 0)
                        if !steps.isEmpty, !isLastStep {
                            Button { completionSheetPresented = true } label: {
                                Label("Kochen abschließen", systemImage: "checkmark.circle")
                                    .frame(minHeight: 44)
                            }
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier("cooking.finishEarly")
                        }
                        helpersSection
                    }
                    .padding(.horizontal, VitaSpacing.page)
                    .padding(.top, VitaSpacing.small)
                    .padding(.bottom, VitaSpacing.xLarge)
                    .frame(minHeight: proxy.size.height)
                }
                .scrollIndicators(.hidden)
            }
            .background {
                cookingBackground.ignoresSafeArea().accessibilityHidden(true)
            }
            .safeAreaInset(edge: .bottom) { navigationButtons }
            .navigationTitle(recipe.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { closeCooking() } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Kochmodus beenden")
                    .accessibilityIdentifier("cooking.close")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { scannerPresented = true } label: {
                        Image(systemName: "barcode.viewfinder")
                    }
                    .badge(scannedProducts.count)
                    .accessibilityLabel("Produkt scannen")
                    .accessibilityIdentifier("cooking.scan")
                }
            }
            .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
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
        // Der Kochmodus ist immer dunkel und vollflächig in der Rezeptfarbe.
        .preferredColorScheme(.dark)
        .tint(.white)
    }

    /// Dunkler Verlauf aus der Rezeptfarbe.
    private var cookingBackground: some View {
        let base = RecipeAppearance(recipe).color.vitaSymbolFill
        return LinearGradient(
            colors: [base.mix(with: .black, by: 0.45), base.mix(with: .black, by: 0.8)],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}
