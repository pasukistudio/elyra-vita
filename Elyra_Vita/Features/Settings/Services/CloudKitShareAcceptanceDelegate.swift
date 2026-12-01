import CloudKit
import UIKit

final class CloudKitShareAcceptanceDelegate: NSObject, UIApplicationDelegate {
    func application(
        _: UIApplication,
        userDidAcceptCloudKitShareWith metadata: CKShare.Metadata
    ) {
        let container = CKContainer(identifier: CloudKitHouseholdSharingService.containerIdentifier)
        let operation = CKAcceptSharesOperation(shareMetadatas: [metadata])
        operation.acceptSharesCompletionBlock = { error in
            if let error {
                print("CloudKit share acceptance failed: \(error.localizedDescription)")
                return
            }
            NotificationCenter.default.post(name: .cloudKitShareAccepted, object: metadata)
        }
        container.add(operation)
    }
}

extension Notification.Name {
    static let cloudKitShareAccepted = Notification.Name("ElyraVita.cloudKitShareAccepted")
}
