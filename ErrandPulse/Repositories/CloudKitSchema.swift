import CloudKit

/// CloudKit schema constants for household data.
enum CloudKitSchema {
    static let zoneName = "ErrandPulseHouseholdZone"
    static let householdRecordType = "Household"
    static let memberRecordType = "Member"
    static let errandRecordType = "Errand"

    static let householdRecordPrefix = "household-"
    static let memberRecordPrefix = "member-"
    static let errandRecordPrefix = "errand-"

    /// Custom zone in the owner's private database. Sharing requires a custom zone.
    static var privateZoneID: CKRecordZone.ID {
        CKRecordZone(zoneName: zoneName).zoneID
    }
}

/// Record field names shared by the mapper and tests.
enum CloudKitField {
    static let name: CKRecord.FieldKey = "name"
    static let ownerDisplayName: CKRecord.FieldKey = "ownerDisplayName"
    static let householdID: CKRecord.FieldKey = "householdID"
    static let displayName: CKRecord.FieldKey = "displayName"
    static let role: CKRecord.FieldKey = "role"
    static let title: CKRecord.FieldKey = "title"
    static let note: CKRecord.FieldKey = "note"
    static let status: CKRecord.FieldKey = "status"
    static let assigneeID: CKRecord.FieldKey = "assigneeID"
    static let dueStart: CKRecord.FieldKey = "dueStart"
    static let dueEnd: CKRecord.FieldKey = "dueEnd"
    static let createdAt: CKRecord.FieldKey = "createdAt"
    static let updatedAt: CKRecord.FieldKey = "updatedAt"
}
