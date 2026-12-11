import AVFoundation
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

    func updateUIViewController(_: DataScannerViewController, context _: Context) {}

    // MARK: - Delegate

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let onBarcode: (String) -> Void
        private var didScan = false
        private var didStart = false

        init(onBarcode: @escaping (String) -> Void) {
            self.onBarcode = onBarcode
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

// MARK: - BarcodeScannerScreen

/// Der Scanner im Vollbild mit einem Knopf zum Schließen.
struct BarcodeScannerScreen: View {
    @Environment(\.dismiss) private var dismiss

    let onBarcode: (String) -> Void
    let onUnavailable: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            BarcodeScannerView(onBarcode: onBarcode, onUnavailable: onUnavailable)
                .ignoresSafeArea()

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
            .padding(.leading, 16)
            .padding(.top, 8)
            .accessibilityLabel("Scanner schließen")
        }
        .background(Color.black.ignoresSafeArea())
    }
}
