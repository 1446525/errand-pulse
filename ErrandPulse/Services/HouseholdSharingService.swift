import CloudKit
import Foundation

enum HouseholdSharingError: Error, LocalizedError, Equatable {
    case householdNotFound
    case shareUnavailable

    var errorDescription: String? {
        switch self {
        case .householdNotFound:
            return "Create a household before sharing it."
        case .shareUnavailable:
            return "CloudKit did not return a share for this household."
        }
    }
}

/// Creates and accepts `CKShare` invitations for a household.
final class HouseholdSharingService {
    private let container: CKContainer
    private let privateDatabase: CKDatabase
    private let zoneID: CKRecordZone.ID

    init(container: CKContainer = CKContainer(identifier: AppConfiguration.cloudKitContainerIdentifier)) {
        self.container = container
        self.privateDatabase = container.privateCloudDatabase
        self.zoneID = CloudKitSchema.privateZoneID
    }

    /// Returns the existing share, or creates and saves an invite-only share for the household.
    ///
    /// The household record is the share root. CloudKit shares the child `Member` and
    /// `Errand` records because they reference the household with a parent reference.
    func createShare(for household: Household) async throws -> CKShare {
        let recordID = CloudKitRecordMapper.householdRecordID(for: household.id, zoneID: zoneID)
        guard let householdRecord = try await privateDatabase.fetchRecordIfExists(for: recordID) else {
            throw HouseholdSharingError.householdNotFound
        }
        if let shareReference = householdRecord.share {
            if let existingRecord = try await privateDatabase.fetchRecordIfExists(
                for: shareReference.recordID
            ), let existingShare = existingRecord as? CKShare {
                return existingShare
            }
            throw HouseholdSharingError.shareUnavailable
        }

        let share = CKShare(rootRecord: householdRecord)
        share[CKShare.SystemFieldKey.title] = household.name as CKRecordValue
        share.publicPermission = .none
        let (saveResults, _) = try await privateDatabase.modifyRecords(
            saving: [householdRecord, share],
            deleting: []
        )
        for (_, result) in saveResults {
            if case let .failure(error) = result {
                throw error
            }
        }
        guard let shareResult = saveResults[share.recordID] else {
            throw HouseholdSharingError.shareUnavailable
        }
        let savedRecord = try shareResult.get()
        guard let savedShare = savedRecord as? CKShare else {
            throw HouseholdSharingError.shareUnavailable
        }
        return savedShare
    }

    func fetchShare(for household: Household) async throws -> CKShare? {
        let recordID = CloudKitRecordMapper.householdRecordID(for: household.id, zoneID: zoneID)
        guard let householdRecord = try await privateDatabase.fetchRecordIfExists(for: recordID) else {
            return nil
        }
        guard let shareReference = householdRecord.share else {
            return nil
        }
        guard let record = try await privateDatabase.fetchRecordIfExists(for: shareReference.recordID) else {
            return nil
        }
        return record as? CKShare
    }

    func fetchOrCreateShare(for household: Household) async throws -> CKShare {
        if let existingShare = try await fetchShare(for: household) {
            return existingShare
        }
        return try await createShare(for: household)
    }

    func shareMetadata(for url: URL) async throws -> CKShare.Metadata {
        try await container.shareMetadata(for: url)
    }

    /// Accepts a share that CloudKit delivered from an invitation link.
    @discardableResult
    func acceptShare(metadata: CKShare.Metadata) async throws -> CKShare {
        let shareContainer = CKContainer(identifier: metadata.containerIdentifier)
        return try await shareContainer.accept(metadata)
    }

    /// Fetches share metadata for a URL and accepts the share.
    @discardableResult
    func acceptShare(url: URL) async throws -> CKShare {
        let metadata = try await shareMetadata(for: url)
        return try await acceptShare(metadata: metadata)
    }
}
