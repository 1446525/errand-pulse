import XCTest
@testable import ErrandPulse

final class HouseholdModelTests: XCTestCase {
    private let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

    func testNewHouseholdCreatesOwnerMember() {
        let household = Household(
            name: "Home",
            ownerDisplayName: "Alex",
            createdAt: baseDate,
            updatedAt: baseDate
        )
        XCTAssertFalse(household.id.isEmpty)
        XCTAssertEqual(household.members.count, 1)
        XCTAssertEqual(household.members.first?.displayName, "Alex")
        XCTAssertEqual(household.members.first?.role, .owner)
        XCTAssertEqual(household.scope, .privateDatabase)
    }

    func testValidation() {
        let owner = Member(id: "m1", displayName: "Alex", role: .owner, updatedAt: baseDate)
        let valid = Household(name: "Home", ownerDisplayName: "Alex", members: [owner])
        XCTAssertNoThrow(try valid.validate())

        XCTAssertThrowsError(
            try Household(name: " ", ownerDisplayName: "Alex", members: [owner]).validate()
        ) { error in
            assertError(error, equals: HouseholdValidationError.emptyName)
        }
        XCTAssertThrowsError(
            try Household(name: "Home", ownerDisplayName: " ", members: [owner]).validate()
        ) { error in
            assertError(error, equals: HouseholdValidationError.emptyOwnerDisplayName)
        }
        let memberOnly = Member(id: "m2", displayName: "Sam", role: .member, updatedAt: baseDate)
        XCTAssertThrowsError(
            try Household(name: "Home", ownerDisplayName: "Alex", members: [memberOnly]).validate()
        ) { error in
            assertError(error, equals: HouseholdValidationError.missingOwnerMember)
        }
        let unnamedOwner = Member(id: "m3", displayName: " ", role: .owner, updatedAt: baseDate)
        XCTAssertThrowsError(
            try Household(name: "Home", ownerDisplayName: "Alex", members: [unnamedOwner]).validate()
        ) { error in
            assertError(error, equals: HouseholdValidationError.emptyMemberDisplayName)
        }
    }

    func testMemberRoles() {
        XCTAssertEqual(MemberRole.allCases.map(\.rawValue), ["owner", "member"])
    }

    func testCodableRoundTrip() throws {
        let owner = Member(id: "m1", displayName: "Alex", role: .owner, updatedAt: baseDate)
        let member = Member(
            id: "m2",
            displayName: "Sam",
            role: .member,
            updatedAt: baseDate.addingTimeInterval(60)
        )
        let household = Household(
            id: "house-1",
            name: "Home",
            ownerDisplayName: "Alex",
            members: [owner, member],
            scope: .sharedDatabase,
            createdAt: baseDate,
            updatedAt: baseDate.addingTimeInterval(120)
        )
        let data = try JSONEncoder().encode(household)
        let decoded = try JSONDecoder().decode(Household.self, from: data)
        XCTAssertEqual(decoded, household)
        XCTAssertEqual(decoded.scope, .sharedDatabase)
    }
}
