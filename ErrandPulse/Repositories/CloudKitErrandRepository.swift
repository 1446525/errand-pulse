import CloudKit
import Foundation

/// CloudKit repository that stores the owner's household in the private database and
/// reads accepted household shares from the shared database.
final class CloudKitErrandRepository: ErrandRepository {
    private struct LoadedBoard {
        let snapshot: HouseholdSnapshot
        let database: CKDatabase
        let zoneID: CKRecordZone.ID
    }

    private let privateDatabase: CKDatabase
    private let sharedDatabase: CKDatabase
    private let cache: HouseholdCache
    private let now: () -> Date

    init(
        container: CKContainer = CKContainer(identifier: AppConfiguration.cloudKitContainerIdentifier),
        cache: HouseholdCache = LocalHouseholdCache(),
        now: @escaping () -> Date = Date.init
    ) {
        self.privateDatabase = container.privateCloudDatabase
        self.sharedDatabase = container.sharedCloudDatabase
        self.cache = cache
        self.now = now
    }

    // MARK: - Household

    func fetchHousehold() async throws -> Household? {
        do {
            guard let board = try await loadRemoteBoard() else {
                clearCache()
                return nil
            }
            saveToCache(board.snapshot)
            return board.snapshot.household
        } catch {
            if let cached = try? cache.loadSnapshot() {
                return cached.household
            }
            throw error
        }
    }

    func createHousehold(name: String, ownerDisplayName: String) async throws -> Household {
        let existingBoard = try await loadRemoteBoard()
        guard existingBoard == nil else {
            throw ErrandRepositoryError.householdAlreadyExists
        }
        let date = now()
        let household = Household(
            name: name,
            ownerDisplayName: ownerDisplayName,
            createdAt: date,
            updatedAt: date
        )
        try household.validate()
        try await ensurePrivateZoneExists()
        let zoneID = CloudKitSchema.privateZoneID
        let householdRecord = CloudKitRecordMapper.makeRecord(for: household, zoneID: zoneID)
        let memberRecords = household.members.map { member in
            CloudKitRecordMapper.makeRecord(for: member, householdID: household.id, zoneID: zoneID)
        }
        try await saveRecords([householdRecord] + memberRecords, deleting: [], in: privateDatabase)
        saveToCache(HouseholdSnapshot(household: household, errands: []))
        return household
    }

    func updateHousehold(_ household: Household) async throws -> Household {
        guard let board = try await loadRemoteBoard() else {
            throw ErrandRepositoryError.householdNotFound
        }
        let existingHousehold = board.snapshot.household
        guard household.id == existingHousehold.id else {
            throw ErrandRepositoryError.householdNotFound
        }
        var updated = household
        updated.scope = existingHousehold.scope
        updated.updatedAt = now()
        try updated.validate()

        let householdRecordID = CloudKitRecordMapper.householdRecordID(
            for: updated.id,
            zoneID: board.zoneID
        )
        let householdRecord: CKRecord
        if let existingRecord = try await board.database.fetchRecordIfExists(for: householdRecordID) {
            CloudKitRecordMapper.apply(household: updated, to: existingRecord)
            householdRecord = existingRecord
        } else {
            householdRecord = CloudKitRecordMapper.makeRecord(for: updated, zoneID: board.zoneID)
        }

        let existingMemberRecords = try await queryRecords(
            ofType: CloudKitSchema.memberRecordType,
            inZone: board.zoneID,
            database: board.database
        )
        var memberRecordsByID: [String: CKRecord] = [:]
        for record in existingMemberRecords {
            let memberID = CloudKitRecordMapper.modelID(
                fromRecordName: record.recordID.recordName,
                prefix: CloudKitSchema.memberRecordPrefix
            )
            memberRecordsByID[memberID] = record
        }

        var memberRecordsToSave: [CKRecord] = []
        for member in updated.members {
            if let record = memberRecordsByID[member.id] {
                CloudKitRecordMapper.apply(member: member, householdID: updated.id, to: record)
                memberRecordsToSave.append(record)
            } else {
                memberRecordsToSave.append(
                    CloudKitRecordMapper.makeRecord(
                        for: member,
                        householdID: updated.id,
                        zoneID: board.zoneID
                    )
                )
            }
        }
        let memberIDs = Set(updated.members.map(\.id))
        let memberRecordIDsToDelete = memberRecordsByID
            .filter { !memberIDs.contains($0.key) }
            .map { $0.value.recordID }
        try await saveRecords(
            [householdRecord] + memberRecordsToSave,
            deleting: memberRecordIDsToDelete,
            in: board.database
        )
        saveToCache(HouseholdSnapshot(household: updated, errands: board.snapshot.errands))
        return updated
    }

    // MARK: - Errands

    func fetchErrands() async throws -> [Errand] {
        do {
            guard let board = try await loadRemoteBoard() else {
                clearCache()
                return []
            }
            saveToCache(board.snapshot)
            return board.snapshot.errands
        } catch {
            if let cached = try? cache.loadSnapshot() {
                return cached.errands
            }
            throw error
        }
    }

    func fetchErrand(id: String) async throws -> Errand? {
        let errands = try await fetchErrands()
        return errands.first { $0.id == id }
    }

    func createErrand(_ errand: Errand) async throws -> Errand {
        let board = try await requireBoard()
        let household = board.snapshot.household
        guard errand.householdID == household.id else {
            throw ErrandRepositoryError.householdMismatch
        }
        guard !board.snapshot.errands.contains(where: { $0.id == errand.id }) else {
            throw ErrandRepositoryError.errandAlreadyExists(errand.id)
        }
        try ErrandRules.validate(errand, for: household)
        try await upsertErrandRecord(errand, in: board)
        let errands = sortedErrands(board.snapshot.errands + [errand])
        saveToCache(HouseholdSnapshot(household: household, errands: errands))
        return errand
    }

    func updateErrand(_ errand: Errand) async throws -> Errand {
        let board = try await requireBoard()
        let household = board.snapshot.household
        guard let existing = board.snapshot.errands.first(where: { $0.id == errand.id }) else {
            throw ErrandRepositoryError.errandNotFound(errand.id)
        }
        var updated = errand
        updated.updatedAt = now()
        try ErrandRules.validateUpdate(updated, existing: existing, for: household)
        try await upsertErrandRecord(updated, in: board)
        let errands = sortedErrands(board.snapshot.errands.map { $0.id == updated.id ? updated : $0 })
        saveToCache(HouseholdSnapshot(household: household, errands: errands))
        return updated
    }

    func deleteErrand(id: String) async throws {
        let board = try await requireBoard()
        guard let errand = board.snapshot.errands.first(where: { $0.id == id }) else {
            throw ErrandRepositoryError.errandNotFound(id)
        }
        let recordID = CloudKitRecordMapper.errandRecordID(for: errand.id, zoneID: board.zoneID)
        do {
            try await saveRecords([], deleting: [recordID], in: board.database)
        } catch {
            if !CloudKitErrorHelper.isNotFound(error) {
                throw error
            }
        }
        let errands = sortedErrands(board.snapshot.errands.filter { $0.id != id })
        saveToCache(HouseholdSnapshot(household: board.snapshot.household, errands: errands))
    }

    func updateErrandStatus(
        id: String,
        to status: ErrandStatus,
        assigneeID: String?
    ) async throws -> Errand {
        let board = try await requireBoard()
        let household = board.snapshot.household
        guard let existing = board.snapshot.errands.first(where: { $0.id == id }) else {
            throw ErrandRepositoryError.errandNotFound(id)
        }
        let updated = try ErrandRules.applyingStatus(
            status,
            to: existing,
            assigneeID: assigneeID,
            in: household,
            now: now()
        )
        try await upsertErrandRecord(updated, in: board)
        let errands = sortedErrands(board.snapshot.errands.map { $0.id == id ? updated : $0 })
        saveToCache(HouseholdSnapshot(household: household, errands: errands))
        return updated
    }

    // MARK: - CloudKit loading

    private func requireBoard() async throws -> LoadedBoard {
        guard let board = try await loadRemoteBoard() else {
            throw ErrandRepositoryError.householdNotFound
        }
        return board
    }

    private func loadRemoteBoard() async throws -> LoadedBoard? {
        if let board = try await loadBoard(
            in: privateDatabase,
            zoneID: CloudKitSchema.privateZoneID,
            scope: .privateDatabase
        ) {
            return board
        }
        return try await loadSharedBoard()
    }

    private func loadSharedBoard() async throws -> LoadedBoard? {
        let zones = try await sharedDatabase.allRecordZones()
        let defaultZoneName = CKRecordZone.default().zoneID.zoneName
        for zone in zones where zone.zoneID.zoneName != defaultZoneName {
            if let board = try await loadBoard(
                in: sharedDatabase,
                zoneID: zone.zoneID,
                scope: .sharedDatabase
            ) {
                return board
            }
        }
        return nil
    }

    private func loadBoard(
        in database: CKDatabase,
        zoneID: CKRecordZone.ID,
        scope: HouseholdScope
    ) async throws -> LoadedBoard? {
        let householdRecords: [CKRecord]
        do {
            householdRecords = try await queryRecords(
                ofType: CloudKitSchema.householdRecordType,
                inZone: zoneID,
                database: database
            )
        } catch {
            if CloudKitErrorHelper.isNotFound(error) {
                return nil
            }
            throw error
        }
        guard let householdRecord = householdRecords.first else {
            return nil
        }
        let memberRecords = try await queryRecords(
            ofType: CloudKitSchema.memberRecordType,
            inZone: zoneID,
            database: database
        )
        let errandRecords = try await queryRecords(
            ofType: CloudKitSchema.errandRecordType,
            inZone: zoneID,
            database: database
        )
        let members = try memberRecords.map { try CloudKitRecordMapper.member(from: $0) }
        let household = try CloudKitRecordMapper.household(
            from: householdRecord,
            members: members,
            scope: scope
        )
        let errands = try errandRecords
            .map { try CloudKitRecordMapper.errand(from: $0) }
            .filter { $0.householdID == household.id }
        let snapshot = HouseholdSnapshot(household: household, errands: sortedErrands(errands))
        return LoadedBoard(snapshot: snapshot, database: database, zoneID: zoneID)
    }

    private func queryRecords(
        ofType recordType: CKRecord.RecordType,
        inZone zoneID: CKRecordZone.ID,
        database: CKDatabase
    ) async throws -> [CKRecord] {
        let query = CKQuery(recordType: recordType, predicate: NSPredicate(value: true))
        let (matchResults, _) = try await database.records(matching: query, inZoneWith: zoneID)
        var records: [CKRecord] = []
        for (_, result) in matchResults {
            switch result {
            case let .success(record):
                records.append(record)
            case let .failure(error):
                if !CloudKitErrorHelper.isNotFound(error) {
                    throw error
                }
            }
        }
        return records
    }

    // MARK: - CloudKit writes

    private func ensurePrivateZoneExists() async throws {
        let zones = try await privateDatabase.allRecordZones()
        if zones.contains(where: { $0.zoneID.zoneName == CloudKitSchema.zoneName }) {
            return
        }
        _ = try await privateDatabase.save(CKRecordZone(zoneName: CloudKitSchema.zoneName))
    }

    private func upsertErrandRecord(_ errand: Errand, in board: LoadedBoard) async throws {
        let recordID = CloudKitRecordMapper.errandRecordID(for: errand.id, zoneID: board.zoneID)
        if let record = try await board.database.fetchRecordIfExists(for: recordID) {
            CloudKitRecordMapper.apply(errand: errand, to: record)
            _ = try await board.database.save(record)
        } else {
            let record = CloudKitRecordMapper.makeRecord(for: errand, zoneID: board.zoneID)
            _ = try await board.database.save(record)
        }
    }

    private func saveRecords(
        _ recordsToSave: [CKRecord],
        deleting recordIDsToDelete: [CKRecord.ID],
        in database: CKDatabase
    ) async throws {
        guard !recordsToSave.isEmpty || !recordIDsToDelete.isEmpty else {
            return
        }
        let (saveResults, deleteResults) = try await database.modifyRecords(
            saving: recordsToSave,
            deleting: recordIDsToDelete
        )
        for (_, result) in saveResults {
            if case let .failure(error) = result {
                throw error
            }
        }
        for (_, result) in deleteResults {
            if case let .failure(error) = result {
                throw error
            }
        }
    }

    // MARK: - Cache

    private func sortedErrands(_ errands: [Errand]) -> [Errand] {
        errands.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt < rhs.createdAt
            }
            return lhs.id < rhs.id
        }
    }

    private func saveToCache(_ snapshot: HouseholdSnapshot) {
        try? cache.saveSnapshot(snapshot)
    }

    private func clearCache() {
        try? cache.clear()
    }
}
