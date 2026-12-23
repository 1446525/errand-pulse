import CloudKit
import XCTest
@testable import ErrandPulse

final class CloudKitRecordMapperTests: XCTestCase {
    private let zoneID = CKRecordZone(zoneName: "TestZone").zoneID
    private let createdAt = Date(timeIntervalSince1970: 1_700_000_000)
    private let updatedAt = Date(timeIntervalSince1970: 1_700_000_100)

    func testHouseholdRecordRoundTrip() throws {
        let owner = Member(id: "m1", displayName: "Alex", role: .owner, updatedAt: updatedAt)
        let household = Household(
            id: "h1",
            name: "Home",
            ownerDisplayName: "Alex",
            members: [owner],
            createdAt: createdAt,
            updatedAt: updatedAt
        )
        let record = CloudKitRecordMapper.makeRecord(for: household, zoneID: zoneID)
        XCTAssertEqual(record.recordType, "Household")
        XCTAssertEqual(record.recordID, CKRecord.ID(recordName: "household-h1", zoneID: zoneID))
        XCTAssertEqual(record["name"] as? String, "Home")
        XCTAssertEqual(record["ownerDisplayName"] as? String, "Alex")
        XCTAssertEqual(record["createdAt"] as? Date, createdAt)
        XCTAssertEqual(record["updatedAt"] as? Date, updatedAt)
        XCTAssertNil(record.parent)

        let decoded = try CloudKitRecordMapper.household(
            from: record,
            members: [owner],
            scope: .privateDatabase
        )
        XCTAssertEqual(decoded.id, "h1")
        XCTAssertEqual(decoded.name, "Home")
        XCTAssertEqual(decoded.ownerDisplayName, "Alex")
        XCTAssertEqual(decoded.members, [owner])
        XCTAssertEqual(decoded.scope, .privateDatabase)
        XCTAssertEqual(decoded.createdAt, createdAt)
        XCTAssertEqual(decoded.updatedAt, updatedAt)

        let shared = try CloudKitRecordMapper.household(
            from: record,
            members: [owner],
            scope: .sharedDatabase
        )
        XCTAssertEqual(shared.scope, .sharedDatabase)
    }

    func testMemberRecordSetsParentReference() throws {
        let member = Member(id: "m1", displayName: "Sam", role: .member, updatedAt: updatedAt)
        let record = CloudKitRecordMapper.makeRecord(for: member, householdID: "h1", zoneID: zoneID)
        XCTAssertEqual(record.recordType, "Member")
        XCTAssertEqual(record.recordID.recordName, "member-m1")
        XCTAssertEqual(record["displayName"] as? String, "Sam")
        XCTAssertEqual(record["role"] as? String, "member")
        XCTAssertEqual(record["householdID"] as? String, "h1")
        XCTAssertEqual(record["updatedAt"] as? Date, updatedAt)

        let parent = try XCTUnwrap(record.parent)
        XCTAssertEqual(parent.recordID, CKRecord.ID(recordName: "household-h1", zoneID: zoneID))
        XCTAssertEqual(parent.action, CKRecord.Reference.Action.none)

        let decoded = try CloudKitRecordMapper.member(from: record)
        XCTAssertEqual(decoded, member)
    }

    func testErrandRecordRoundTrip() throws {
        let errand = Errand(
            id: "e1",
            householdID: "h1",
            title: "Buy milk",
            note: "Oat",
            status: .claimed,
            assigneeID: "m1",
            dueStart: createdAt,
            dueEnd: updatedAt,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
        let record = CloudKitRecordMapper.makeRecord(for: errand, zoneID: zoneID)
        XCTAssertEqual(record.recordType, "Errand")
        XCTAssertEqual(record.recordID.recordName, "errand-e1")
        XCTAssertEqual(record["householdID"] as? String, "h1")
        XCTAssertEqual(record["title"] as? String, "Buy milk")
        XCTAssertEqual(record["note"] as? String, "Oat")
        XCTAssertEqual(record["status"] as? String, "claimed")
        XCTAssertEqual(record["assigneeID"] as? String, "m1")
        XCTAssertEqual(record["dueStart"] as? Date, createdAt)
        XCTAssertEqual(record["dueEnd"] as? Date, updatedAt)
        XCTAssertEqual(record["createdAt"] as? Date, createdAt)
        XCTAssertEqual(record["updatedAt"] as? Date, updatedAt)

        let parent = try XCTUnwrap(record.parent)
        XCTAssertEqual(parent.recordID, CKRecord.ID(recordName: "household-h1", zoneID: zoneID))
        XCTAssertEqual(parent.action, CKRecord.Reference.Action.none)

        let decoded = try CloudKitRecordMapper.errand(from: record)
        XCTAssertEqual(decoded, errand)
    }

    func testErrandOptionalFieldsRoundTripAndApplyClearsFields() throws {
        var errand = Errand(
            id: "e2",
            householdID: "h1",
            title: "Water plants",
            createdAt: createdAt,
            updatedAt: createdAt
        )
        let record = CloudKitRecordMapper.makeRecord(for: errand, zoneID: zoneID)
        XCTAssertNil(record["assigneeID"])
        XCTAssertNil(record["dueStart"])
        XCTAssertNil(record["dueEnd"])
        XCTAssertEqual(record["note"] as? String, "")

        let decoded = try CloudKitRecordMapper.errand(from: record)
        XCTAssertEqual(decoded, errand)

        errand.assigneeID = "m1"
        errand.dueStart = createdAt
        errand.dueEnd = updatedAt
        CloudKitRecordMapper.apply(errand: errand, to: record)
        XCTAssertEqual(record["assigneeID"] as? String, "m1")
        XCTAssertEqual(record["dueStart"] as? Date, createdAt)
        XCTAssertEqual(record["dueEnd"] as? Date, updatedAt)

        errand.assigneeID = nil
        errand.dueStart = nil
        errand.dueEnd = nil
        CloudKitRecordMapper.apply(errand: errand, to: record)
        XCTAssertNil(record["assigneeID"])
        XCTAssertNil(record["dueStart"])
        XCTAssertNil(record["dueEnd"])
    }

    func testMappingErrorsForMissingAndInvalidFields() {
        let householdRecord = CKRecord(
            recordType: "Household",
            recordID: CloudKitRecordMapper.householdRecordID(for: "h1", zoneID: zoneID)
        )
        householdRecord["ownerDisplayName"] = "Alex" as CKRecordValue
        XCTAssertThrowsError(
            try CloudKitRecordMapper.household(
                from: householdRecord,
                members: [],
                scope: .privateDatabase
            )
        ) { error in
            assertError(error, equals: CloudKitMappingError.missingField("name"))
        }

        let memberRecord = CKRecord(
            recordType: "Member",
            recordID: CloudKitRecordMapper.memberRecordID(for: "m1", zoneID: zoneID)
        )
        memberRecord["displayName"] = "Sam" as CKRecordValue
        memberRecord["role"] = "guest" as CKRecordValue
        memberRecord["updatedAt"] = createdAt as CKRecordValue
        XCTAssertThrowsError(try CloudKitRecordMapper.member(from: memberRecord)) { error in
            assertError(error, equals: CloudKitMappingError.invalidField("role"))
        }

        let missingRoleRecord = CKRecord(recordType: "Member", recordID: memberRecord.recordID)
        missingRoleRecord["displayName"] = "Sam" as CKRecordValue
        XCTAssertThrowsError(try CloudKitRecordMapper.member(from: missingRoleRecord)) { error in
            assertError(error, equals: CloudKitMappingError.missingField("role"))
        }

        let errandRecord = CKRecord(
            recordType: "Errand",
            recordID: CloudKitRecordMapper.errandRecordID(for: "e1", zoneID: zoneID)
        )
        errandRecord["householdID"] = "h1" as CKRecordValue
        errandRecord["title"] = "Buy milk" as CKRecordValue
        errandRecord["status"] = "blocked" as CKRecordValue
        errandRecord["createdAt"] = createdAt as CKRecordValue
        errandRecord["updatedAt"] = createdAt as CKRecordValue
        XCTAssertThrowsError(try CloudKitRecordMapper.errand(from: errandRecord)) { error in
            assertError(error, equals: CloudKitMappingError.invalidField("status"))
        }

        let missingStatusRecord = CKRecord(recordType: "Errand", recordID: errandRecord.recordID)
        missingStatusRecord["householdID"] = "h1" as CKRecordValue
        missingStatusRecord["title"] = "Buy milk" as CKRecordValue
        XCTAssertThrowsError(try CloudKitRecordMapper.errand(from: missingStatusRecord)) { error in
            assertError(error, equals: CloudKitMappingError.missingField("status"))
        }
    }

    func testModelIDStripsKnownPrefixes() {
        XCTAssertEqual(
            CloudKitRecordMapper.modelID(fromRecordName: "errand-e1", prefix: "errand-"),
            "e1"
        )
        XCTAssertEqual(
            CloudKitRecordMapper.modelID(fromRecordName: "plain-name", prefix: "errand-"),
            "plain-name"
        )
    }
}
