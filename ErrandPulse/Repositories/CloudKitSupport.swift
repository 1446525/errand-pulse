import CloudKit

enum CloudKitErrorHelper {
    /// Returns true when CloudKit reports a missing record or zone.
    static func isNotFound(_ error: Error) -> Bool {
        guard let error = error as? CKError else {
            return false
        }
        switch error.code {
        case .unknownItem, .zoneNotFound, .userDeletedZone:
            return true
        default:
            return false
        }
    }
}

extension CKDatabase {
    /// Fetches a record by ID. Returns nil when the record does not exist.
    func fetchRecordIfExists(for recordID: CKRecord.ID) async throws -> CKRecord? {
        let results = try await records(for: [recordID])
        guard let result = results[recordID] else {
            return nil
        }
        do {
            return try result.get()
        } catch {
            if CloudKitErrorHelper.isNotFound(error) {
                return nil
            }
            throw error
        }
    }
}
