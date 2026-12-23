import CloudKit
import Foundation

enum CloudKitMappingError: Error, LocalizedError, Equatable {
    case missingField(String)
    case invalidField(String)

    var errorDescription: String? {
        switch self {
        case let .missingField(field):
            return "CloudKit record is missing the '\(field)' field."
        case let .invalidField(field):
            return "CloudKit record has an invalid '\(field)' field."
        }
    }
}

/// Converts between household models and CloudKit records.
enum CloudKitRecordMapper {
    // MARK: - Record IDs

    static func householdRecordID(for householdID: String, zoneID: CKRecordZone.ID) -> CKRecord.ID {
        CKRecord.ID(recordName: CloudKitSchema.householdRecordPrefix + householdID, zoneID: zoneID)
    }

    static func memberRecordID(for memberID: String, zoneID: CKRecordZone.ID) -> CKRecord.ID {
        CKRecord.ID(recordName: CloudKitSchema.memberRecordPrefix + memberID, zoneID: zoneID)
    }

    static func errandRecordID(for errandID: String, zoneID: CKRecordZone.ID) -> CKRecord.ID {
        CKRecord.ID(recordName: CloudKitSchema.errandRecordPrefix + errandID, zoneID: zoneID)
    }

    static func modelID(fromRecordName recordName: String, prefix: String) -> String {
        guard recordName.hasPrefix(prefix) else {
            return recordName
        }
        return String(recordName.dropFirst(prefix.count))
    }

    /// Parent reference that puts child records into the household's share hierarchy.
    static func parentReference(householdID: String, zoneID: CKRecordZone.ID) -> CKRecord.Reference {
        CKRecord.Reference(
            recordID: householdRecordID(for: householdID, zoneID: zoneID),
            action: .none
        )
    }

    // MARK: - Household

    static func makeRecord(for household: Household, zoneID: CKRecordZone.ID) -> CKRecord {
        let record = CKRecord(
            recordType: CloudKitSchema.householdRecordType,
            recordID: householdRecordID(for: household.id, zoneID: zoneID)
        )
        apply(household: household, to: record)
        return record
    }

    static func apply(household: Household, to record: CKRecord) {
        record[CloudKitField.name] = household.name as CKRecordValue
        record[CloudKitField.ownerDisplayName] = household.ownerDisplayName as CKRecordValue
        record[CloudKitField.createdAt] = household.createdAt as CKRecordValue
        record[CloudKitField.updatedAt] = household.updatedAt as CKRecordValue
    }

    static func household(
        from record: CKRecord,
        members: [Member],
        scope: HouseholdScope
    ) throws -> Household {
        let name: String = try requiredString(CloudKitField.name, in: record)
        let ownerDisplayName: String = try requiredString(CloudKitField.ownerDisplayName, in: record)
        let createdAt: Date = try requiredDate(CloudKitField.createdAt, in: record)
        let updatedAt: Date = try requiredDate(CloudKitField.updatedAt, in: record)
        let id = modelID(
            fromRecordName: record.recordID.recordName,
            prefix: CloudKitSchema.householdRecordPrefix
        )
        return Household(
            id: id,
            name: name,
            ownerDisplayName: ownerDisplayName,
            members: members,
            scope: scope,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    // MARK: - Member

    static func makeRecord(for member: Member, householdID: String, zoneID: CKRecordZone.ID) -> CKRecord {
        let record = CKRecord(
            recordType: CloudKitSchema.memberRecordType,
            recordID: memberRecordID(for: member.id, zoneID: zoneID)
        )
        apply(member: member, householdID: householdID, to: record)
        return record
    }

    static func apply(member: Member, householdID: String, to record: CKRecord) {
        record[CloudKitField.displayName] = member.displayName as CKRecordValue
        record[CloudKitField.role] = member.role.rawValue as CKRecordValue
        record[CloudKitField.householdID] = householdID as CKRecordValue
        record[CloudKitField.updatedAt] = member.updatedAt as CKRecordValue
        record.parent = parentReference(householdID: householdID, zoneID: record.recordID.zoneID)
    }

    static func member(from record: CKRecord) throws -> Member {
        let displayName: String = try requiredString(CloudKitField.displayName, in: record)
        guard let rawRole = record[CloudKitField.role] as? String else {
            throw CloudKitMappingError.missingField(CloudKitField.role)
        }
        guard let role = MemberRole(rawValue: rawRole) else {
            throw CloudKitMappingError.invalidField(CloudKitField.role)
        }
        let updatedAt: Date = try requiredDate(CloudKitField.updatedAt, in: record)
        let id = modelID(
            fromRecordName: record.recordID.recordName,
            prefix: CloudKitSchema.memberRecordPrefix
        )
        return Member(id: id, displayName: displayName, role: role, updatedAt: updatedAt)
    }

    // MARK: - Errand

    static func makeRecord(for errand: Errand, zoneID: CKRecordZone.ID) -> CKRecord {
        let record = CKRecord(
            recordType: CloudKitSchema.errandRecordType,
            recordID: errandRecordID(for: errand.id, zoneID: zoneID)
        )
        apply(errand: errand, to: record)
        return record
    }

    static func apply(errand: Errand, to record: CKRecord) {
        record[CloudKitField.householdID] = errand.householdID as CKRecordValue
        record[CloudKitField.title] = errand.title as CKRecordValue
        record[CloudKitField.note] = errand.note as CKRecordValue
        record[CloudKitField.status] = errand.status.rawValue as CKRecordValue
        record[CloudKitField.createdAt] = errand.createdAt as CKRecordValue
        record[CloudKitField.updatedAt] = errand.updatedAt as CKRecordValue
        if let assigneeID = errand.assigneeID {
            record[CloudKitField.assigneeID] = assigneeID as CKRecordValue
        } else {
            record[CloudKitField.assigneeID] = nil
        }
        if let dueStart = errand.dueStart {
            record[CloudKitField.dueStart] = dueStart as CKRecordValue
        } else {
            record[CloudKitField.dueStart] = nil
        }
        if let dueEnd = errand.dueEnd {
            record[CloudKitField.dueEnd] = dueEnd as CKRecordValue
        } else {
            record[CloudKitField.dueEnd] = nil
        }
        record.parent = parentReference(householdID: errand.householdID, zoneID: record.recordID.zoneID)
    }

    static func errand(from record: CKRecord) throws -> Errand {
        let householdID: String = try requiredString(CloudKitField.householdID, in: record)
        let title: String = try requiredString(CloudKitField.title, in: record)
        let note = (record[CloudKitField.note] as? String) ?? ""
        guard let rawStatus = record[CloudKitField.status] as? String else {
            throw CloudKitMappingError.missingField(CloudKitField.status)
        }
        guard let status = ErrandStatus(rawValue: rawStatus) else {
            throw CloudKitMappingError.invalidField(CloudKitField.status)
        }
        let assigneeID = record[CloudKitField.assigneeID] as? String
        let dueStart = record[CloudKitField.dueStart] as? Date
        let dueEnd = record[CloudKitField.dueEnd] as? Date
        let createdAt: Date = try requiredDate(CloudKitField.createdAt, in: record)
        let updatedAt: Date = try requiredDate(CloudKitField.updatedAt, in: record)
        let id = modelID(
            fromRecordName: record.recordID.recordName,
            prefix: CloudKitSchema.errandRecordPrefix
        )
        return Errand(
            id: id,
            householdID: householdID,
            title: title,
            note: note,
            status: status,
            assigneeID: assigneeID,
            dueStart: dueStart,
            dueEnd: dueEnd,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    // MARK: - Helpers

    private static func requiredString(_ field: CKRecord.FieldKey, in record: CKRecord) throws -> String {
        guard let value = record[field] as? String else {
            throw CloudKitMappingError.missingField(field)
        }
        return value
    }

    private static func requiredDate(_ field: CKRecord.FieldKey, in record: CKRecord) throws -> Date {
        guard let value = record[field] as? Date else {
            throw CloudKitMappingError.missingField(field)
        }
        return value
    }
}
