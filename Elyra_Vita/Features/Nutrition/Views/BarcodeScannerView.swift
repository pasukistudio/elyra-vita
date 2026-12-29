import AVFoundation
import SwiftData
import SwiftUI
import VisionKit

// MARK: - Meldung

/// Meldung, wenn der Scanner nicht startet: verweigerte Kamera ist ein anderer Fall als ein fehlender Scanner.
enum BarcodeScannerMessage {
    static var unavailable: String {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .denied, .restricted:
            "Elyra Vita darf die Kamera nicht benutzen. Du kannst das in den iPhone-Einstellungen unter Elyra Vita > Kamera erlauben."
        default:
            "Der Barcode-Scanner ist auf diesem Gerät nicht verfügbar."
        }
    }
}

// MARK: - BarcodeScannerView

/// Native Apple-Scanner für EAN/UPC-Barcodes.
struct BarcodeScannerView: UIViewControllerRepresentable {
    // MARK: - Eingaben

    let onBarcode: (String) -> Void
    let onUnavailable: () -> Void
    /// Solange wahr, werden erkannte Barcodes ignoriert (Ergebnis-Karte ist offen).
    var isPaused = false

    func makeCoordinator() -> Coordinator {
        Coordinator(onBarcode: onBarcode)
    }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(
            recognizedDataTypes: [.barcode()],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: true,
            isHighlightingEnabled: true
        )
        controller.delegate = context.coordinator

        // Nicht während makeUIViewController den Sheet-State ändern. Das
        // kann SwiftUI dazu bringen, den präsentierten Inhalt sofort durch
        // den darunterliegenden Dialog zu ersetzen.
        DispatchQueue.main.async {
            context.coordinator.startScanning(
                controller: controller,
                onUnavailable: onUnavailable
            )
        }
        return controller
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {
        context.coordinator.setPaused(isPaused, controller: controller)
    }

    // MARK: - Delegate

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let onBarcode: (String) -> Void
        private var didScan = false
        private var didStart = false

        init(onBarcode: @escaping (String) -> Void) {
            self.onBarcode = onBarcode
        }

        /// „Weiter scannen“: Der Scanner beginnt neu, damit derselbe Barcode
        /// nach dem Wegnehmen erneut erkannt wird.
        func setPaused(_ paused: Bool, controller: DataScannerViewController) {
            guard didStart, didScan, !paused else { return }
            didScan = false
            controller.stopScanning()
            try? controller.startScanning()
        }

        func startScanning(
            controller: DataScannerViewController,
            onUnavailable: @escaping () -> Void
        ) {
            guard !didStart else { return }
            guard DataScannerViewController.isSupported else {
                onUnavailable()
                return
            }

            let start: () -> Void = { [weak self, weak controller] in
                guard let self, let controller, !self.didStart else { return }
                guard DataScannerViewController.isAvailable else {
                    onUnavailable()
                    return
                }

                do {
                    try controller.startScanning()
                    self.didStart = true
                } catch {
                    onUnavailable()
                }
            }

            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized:
                start()
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { granted in
                    DispatchQueue.main.async {
                        if granted {
                            start()
                        } else {
                            onUnavailable()
                        }
                    }
                }
            case .denied, .restricted:
                onUnavailable()
            @unknown default:
                onUnavailable()
            }
        }

        func dataScanner(
            _: DataScannerViewController,
            didAdd addedItems: [RecognizedItem],
            allItems _: [RecognizedItem]
        ) {
            guard !didScan,
                  case let .barcode(barcode) = addedItems.first,
                  let value = barcode.payloadStringValue else { return }

            didScan = true
            // Spürbare Rückmeldung, dass der Barcode erkannt wurde.
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onBarcode(value)
        }
    }
}

// MARK: - Taschenlampe

/// Schaltet die Taschenlampe der Rückkamera.
enum Torch {
    static var isAvailable: Bool {
        AVCaptureDevice.default(for: .video)?.hasTorch ?? false
    }

    @discardableResult
    static func set(_ isOn: Bool) -> Bool {
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else { return false }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.torchMode = isOn ? .on : .off
            return true
        } catch {
            return false
        }
    }
}

// MARK: - BarcodeScannerScreen

/// Der Scanner im Vollbild: Taschenlampe, Barcode von Hand eingeben und eine
/// Ergebnis-Karte, die „Übernehmen“ oder „Weiter scannen“ anbietet.
struct BarcodeScannerScreen: View {
    @Environment(\.dismiss) private var dismiss

    @Query(sort: \CustomFood.name)
    private var customFoods: [CustomFood]

    /// Beschriftung der Übernehmen-Schaltfläche („Übernehmen“, „Hinzufügen“ …).
    var confirmTitle = "Übernehmen"
    /// Ob der Scanner das Anlegen unbekannter Produkte anbietet. Im Kochmodus nicht.
    var allowsCreation = true
    /// Wird mit dem Ergebnis aufgerufen, wenn der Nutzer es übernimmt.
    let onOutcome: (FoodScanOutcome) -> Void

    @State private var phase: Phase = .scanning
    @State private var unavailableMessage: String?
    @State private var torchOn = false
    @State private var manualEntryPresented = false
    @State private var lookupTask: Task<Void, Never>?

    enum Phase: Equatable {
        case scanning
        case loading(String)
        case result(FoodScanOutcome)
        case failed(barcode: String, message: String)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let unavailableMessage {
                unavailableContent(unavailableMessage)
            } else {
                BarcodeScannerView(
                    onBarcode: { barcode in lookUp(barcode) },
                    onUnavailable: { unavailableMessage = BarcodeScannerMessage.unavailable },
                    isPaused: phase != .scanning
                )
                .ignoresSafeArea()
            }

            VStack(spacing: 0) {
                topBar
                Spacer()
                bottomArea
            }
        }
        .onDisappear {
            lookupTask?.cancel()
            if torchOn { Torch.set(false) }
        }
        .sheet(isPresented: $manualEntryPresented) {
            ManualBarcodeEntrySheet { barcode in
                manualEntryPresented = false
                lookUp(barcode)
            }
            .presentationDetents([.height(280)])
        }
    }

    // MARK: Leisten

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Label("Schließen", systemImage: "xmark")
                    .labelStyle(.titleAndIcon)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(.black.opacity(0.55), in: Capsule())
            }
            .accessibilityLabel("Scanner schließen")
            .accessibilityIdentifier("scanner.close")

            Spacer()

            if unavailableMessage == nil, Torch.isAvailable {
                Button {
                    torchOn.toggle()
                    if !Torch.set(torchOn) { torchOn = false }
                } label: {
                    Image(systemName: torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                        .font(.title3)
                        .foregroundStyle(torchOn ? .yellow : .white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.55), in: Circle())
                }
                .accessibilityLabel(torchOn ? "Taschenlampe ausschalten" : "Taschenlampe einschalten")
                .accessibilityIdentifier("scanner.torch")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    @ViewBuilder
    private var bottomArea: some View {
        VStack(spacing: 12) {
            switch phase {
            case .scanning:
                Button {
                    manualEntryPresented = true
                } label: {
                    Label("Barcode eingeben", systemImage: "keyboard")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .frame(minHeight: 44)
                        .background(.black.opacity(0.55), in: Capsule())
                }
                .accessibilityIdentifier("scanner.manual")
            case let .loading(barcode):
                HStack(spacing: 12) {
                    SwiftUI.ProgressView()
                    Text("Produkt \(barcode) wird gesucht …")
                        .font(.subheadline)
                }
                .padding(16)
                .frame(maxWidth: .infinity)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            case let .result(outcome):
                ScanResultCard(
                    outcome: outcome,
                    confirmTitle: confirmTitle,
                    allowsCreation: allowsCreation,
                    onConfirm: { onOutcome(outcome) },
                    onContinue: { phase = .scanning }
                )
            case let .failed(barcode, message):
                VStack(spacing: 12) {
                    Text(message)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                    HStack {
                        Button("Erneut versuchen") { lookUp(barcode) }
                            .buttonStyle(.borderedProminent)
                        Button("Weiter scannen") { phase = .scanning }
                            .buttonStyle(.bordered)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    private func unavailableContent(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.fill")
                .font(.largeTitle)
            Text(message)
                .multilineTextAlignment(.center)
            Text("Du kannst den Barcode auch von Hand eingeben.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.7))
        }
        .foregroundStyle(.white)
        .padding(32)
        .accessibilityElement(children: .combine)
    }

    // MARK: Suche

    private func lookUp(_ barcode: String) {
        lookupTask?.cancel()
        phase = .loading(barcode)
        let ownFood = customFoods
            .first { !$0.barcode.isEmpty && $0.barcode == barcode }?
            .nutritionFood
        lookupTask = Task {
            do {
                let outcome = try await FoodScanOutcome.resolve(
                    barcode: barcode, ownFood: ownFood, lookup: FoodProductLookup()
                )
                guard !Task.isCancelled else { return }
                phase = .result(outcome)
            } catch {
                if OpenFoodFactsService.isCancellation(error) || Task.isCancelled { return }
                phase = .failed(barcode: barcode, message: error.localizedDescription)
            }
        }
    }
}

// MARK: - ScanResultCard

/// Karte mit dem Scan-Ergebnis: Name, Kalorien, Portion und die nächsten Schritte.
private struct ScanResultCard: View {
    let outcome: FoodScanOutcome
    let confirmTitle: String
    let allowsCreation: Bool
    let onConfirm: () -> Void
    let onContinue: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch outcome {
            case let .food(food):
                VStack(alignment: .leading, spacing: 4) {
                    Text(food.name)
                        .font(.headline)
                    if !food.brand.isEmpty {
                        Text(food.brand)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Text(summary(for: food))
                        .font(.subheadline.monospacedDigit())
                    if !food.unknownNutrients.isEmpty {
                        Text("Nicht alle Nährwerte sind angegeben.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                actions(confirm: confirmTitle)
            case let .unknown(barcode):
                Text("Produkt nicht gefunden")
                    .font(.headline)
                Text("Der Barcode \(barcode) ist noch nicht bekannt. "
                    + (allowsCreation ? "Du kannst das Produkt selbst anlegen." : "Lege es auf Heute unter Mahlzeiten bei „Meine Lebensmittel“ an."))
                    .font(.subheadline)
                actions(confirm: allowsCreation ? "Selbst anlegen" : nil)
            case let .incomplete(product):
                Text(product.name.isEmpty ? "Keine Nährwerte hinterlegt" : product.name)
                    .font(.headline)
                Text("Das Produkt ist bekannt, aber ohne Kalorien. "
                    + (allowsCreation ? "Du kannst es mit den Werten von der Packung anlegen."
                        : "Lege es auf Heute unter Mahlzeiten bei „Meine Lebensmittel“ mit den Werten von der Packung an."))
                    .font(.subheadline)
                actions(confirm: allowsCreation ? "Selbst anlegen" : nil)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .accessibilityIdentifier("scanner.resultCard")
    }

    private func actions(confirm: String?) -> some View {
        HStack {
            if let confirm {
                Button(confirm, action: onConfirm)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("scanner.confirm")
            }
            Button("Weiter scannen", action: onContinue)
                .buttonStyle(.bordered)
                .accessibilityIdentifier("scanner.continue")
        }
    }

    private func summary(for food: NutritionFood) -> String {
        let unit = food.unit == "ml" ? "ml" : "g"
        var text = "\(NutritionNumberParser.format(food.caloriesPer100.rounded())) kcal pro 100 \(unit)"
        if let serving = food.servingAmount, serving > 0 {
            let kcal = (food.caloriesPer100 * serving / 100).rounded()
            text += " · Portion \(NutritionNumberParser.format(serving)) \(unit) = "
                + "\(NutritionNumberParser.format(kcal)) kcal"
        }
        return text
    }
}

// MARK: - ManualBarcodeEntrySheet

/// Barcode von Hand eingeben, falls die Kamera nicht erkennt oder fehlt.
struct ManualBarcodeEntrySheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    let onSubmit: (String) -> Void

    private var barcode: String? { BarcodeInput.normalized(text) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Barcode", text: $text)
                        .keyboardType(.numberPad)
                        .focused($focused)
                        .font(.body.monospacedDigit())
                        .accessibilityIdentifier("scanner.manualField")
                } footer: {
                    Text("Die Ziffern unter dem Strichcode, 8 bis 14 Stellen.")
                }
            }
            .navigationTitle("Barcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Suchen") {
                        if let barcode { onSubmit(barcode) }
                    }
                    .disabled(barcode == nil)
                    .accessibilityIdentifier("scanner.manualSubmit")
                }
            }
            .onAppear { focused = true }
        }
    }
}
