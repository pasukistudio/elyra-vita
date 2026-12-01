import CloudKit
import SwiftData
import SwiftUI
import UIKit

struct CloudSharingControllerView: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    let household: Household

    func makeCoordinator() -> Coordinator {
        Coordinator(dismiss: dismiss)
    }

    func makeUIViewController(context: Context) -> UICloudSharingController {
        let service = CloudKitHouseholdSharingService()
        let controller = UICloudSharingController { _, completion in
            Task { @MainActor in
                do {
                    let share = try await service.prepareShare(for: household)
                    try modelContext.save()
                    completion(share, CKContainer(identifier: CloudKitHouseholdSharingService.containerIdentifier), nil)
                } catch {
                    completion(nil, nil, error)
                }
            }
        }
        controller.delegate = context.coordinator
        controller.availablePermissions = [.allowReadOnly, .allowReadWrite]
        return controller
    }

    func updateUIViewController(_: UICloudSharingController, context _: Context) {}

    final class Coordinator: NSObject, UICloudSharingControllerDelegate {
        private let dismiss: DismissAction

        init(dismiss: DismissAction) {
            self.dismiss = dismiss
        }

        func cloudSharingController(
            _ csc: UICloudSharingController,
            failedToSaveShareWithError error: Error
        ) {
            csc.presentingViewController?.dismiss(animated: true)
            print("CloudKit household sharing failed: \(error.localizedDescription)")
        }

        func itemTitle(for _: UICloudSharingController) -> String? {
            "Elyra Vita Haushalt"
        }

        func cloudSharingController(_ csc: UICloudSharingController, didStopSharing _: CKShare) {
            csc.presentingViewController?.dismiss(animated: true)
            dismiss()
        }

        func cloudSharingControllerDidSaveShare(_: UICloudSharingController) {}

        func cloudSharingControllerDidStopSharing(_ csc: UICloudSharingController) {
            csc.presentingViewController?.dismiss(animated: true)
            dismiss()
        }
    }
}
