import CloudKit
import Foundation

@MainActor
final class CloudKitHouseholdSharingService {
    nonisolated static let containerIdentifier = "iCloud.de.pasukistudio.elyra-vita"

    private let container: CKContainer

    init(container: CKContainer = CKContainer(identifier: "iCloud.de.pasukistudio.elyra-vita")) {
        self.container = container
    }

    func prepareShare(for household: Household) async throws -> CKShare {
        if !household.cloudRecordName.isEmpty {
            let recordID = CKRecord.ID(recordName: household.cloudRecordName)
            let record = try await container.privateCloudDatabase.record(for: recordID)
            guard let shareReference = record.share else { throw CloudKitHouseholdSharingError.shareMissing }
            let shareRecord = try await container.privateCloudDatabase.record(for: shareReference.recordID)
            guard let share = shareRecord as? CKShare else { throw CloudKitHouseholdSharingError.shareMissing }
            return share
        }

        let recordID = CKRecord.ID(recordName: household.id.uuidString)
        let rootRecord = CKRecord(recordType: "Household", recordID: recordID)
        rootRecord["name"] = household.name as CKRecordValue
        rootRecord["localID"] = household.id.uuidString as CKRecordValue
        rootRecord["createdAt"] = household.createdAt as CKRecordValue

        let share = CKShare(rootRecord: rootRecord)
        share[CKShare.SystemFieldKey.title] = household.name as CKRecordValue
        share.publicPermission = .none

        let operation = CKModifyRecordsOperation(recordsToSave: [rootRecord, share])
        operation.savePolicy = .ifServerRecordUnchanged
        let savedRecords = try await save(operation)
        guard let savedShare = savedRecords.compactMap({ $0 as? CKShare }).first else {
            throw CloudKitHouseholdSharingError.shareMissing
        }

        household.cloudRecordName = recordID.recordName
        household.updatedAt = .now
        return savedShare
    }

    func importAcceptedHousehold(metadata: CKShare.Metadata) async throws -> Household {
        let record = try await container.sharedCloudDatabase.record(for: metadata.rootRecordID)
        let household = Household(name: (record["name"] as? String) ?? "Geteilter Haushalt")
        household.cloudRecordName = metadata.rootRecordID.recordName
        household.roleRawValue = HouseholdRole.member.rawValue
        return household
    }

    private func save(_ operation: CKModifyRecordsOperation) async throws -> [CKRecord] {
        try await withCheckedThrowingContinuation { continuation in
            operation.modifyRecordsCompletionBlock = { savedRecords, _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: savedRecords ?? [])
                }
            }
            container.privateCloudDatabase.add(operation)
        }
    }
}

enum CloudKitHouseholdSharingError: LocalizedError {
    case shareMissing

    var errorDescription: String? {
        switch self {
        case .shareMissing: "Der iCloud-Haushalt konnte nicht gefunden werden."
        }
    }
}
