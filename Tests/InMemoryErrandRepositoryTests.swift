import XCTest
@testable import ErrandPulse

final class InMemoryErrandRepositoryTests: XCTestCase {
    private let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)

    private final class TestClock {
        var now: Date

        init(_ now: Date) {
            self.now = now
        }

        func advance(by interval: TimeInterval) {
            now = now.addingTimeInterval(interval)
        }
    }

    private func makeRepository(clock: TestClock) -> InMemoryErrandRepository {
        InMemoryErrandRepository(now: { clock.now })
    }

    private func makeErrand(
        householdID: String,
        id: String = "errand-1",
        title: String = "Buy milk",
        status: ErrandStatus = .open,
        assigneeID: String? = nil
    ) -> Errand {
        Errand(
            id: id,
            householdID: householdID,
            title: title,
            status: status,
            assigneeID: assigneeID,
            createdAt: fixedNow,
            updatedAt: fixedNow
        )
    }

    @discardableResult
    private func createHousehold(in repository: InMemoryErrandRepository) async throws -> Household {
        try await repository.createHousehold(name: "Home", ownerDisplayName: "Alex")
    }

    private func ownerID(in repository: InMemoryErrandRepository) async throws -> String {
        let fetched = try await repository.fetchHousehold()
        let household = try XCTUnwrap(fetched)
        let owner = try XCTUnwrap(household.members.first(where: { $0.role == .owner }))
        return owner.id
    }

    func testCreateHouseholdCreatesOwnerMember() async throws {
        let clock = TestClock(fixedNow)
        let repository = makeRepository(clock: clock)
        let household = try await createHousehold(in: repository)
        XCTAssertEqual(household.name, "Home")
        XCTAssertEqual(household.ownerDisplayName, "Alex")
        XCTAssertEqual(household.createdAt, fixedNow)
        XCTAssertEqual(household.updatedAt, fixedNow)
        XCTAssertEqual(household.members.count, 1)
        XCTAssertEqual(household.members.first?.role, .owner)

        let fetched = try await repository.fetchHousehold()
        XCTAssertEqual(fetched, household)
    }

    func testCreateHouseholdRejectsDuplicateAndInvalidName() async throws {
        let clock = TestClock(fixedNow)
        let repository = makeRepository(clock: clock)
        _ = try await createHousehold(in: repository)
        do {
            _ = try await createHousehold(in: repository)
            XCTFail("Expected duplicate household error")
        } catch {
            assertError(error, equals: ErrandRepositoryError.householdAlreadyExists)
        }

        let otherRepository = makeRepository(clock: clock)
        do {
            _ = try await otherRepository.createHousehold(name: " ", ownerDisplayName: "Alex")
            XCTFail("Expected validation error")
        } catch {
            assertError(error, equals: HouseholdValidationError.emptyName)
        }
    }

    func testUpdateHouseholdUpdatesTimestampAndKeepsScope() async throws {
        let clock = TestClock(fixedNow)
        let repository = makeRepository(clock: clock)
        let created = try await createHousehold(in: repository)
        clock.advance(by: 60)
        var edited = created
        edited.name = "New Home"
        edited.scope = .sharedDatabase
        let updated = try await repository.updateHousehold(edited)
        XCTAssertEqual(updated.name, "New Home")
        XCTAssertEqual(updated.scope, .privateDatabase)
        XCTAssertEqual(updated.updatedAt, clock.now)

        let fetched = try await repository.fetchHousehold()
        XCTAssertEqual(fetched, updated)
    }

    func testUpdateHouseholdRequiresExistingHousehold() async {
        let clock = TestClock(fixedNow)
        let repository = makeRepository(clock: clock)
        do {
            let missing = Household(id: "missing", name: "Home", ownerDisplayName: "Alex")
            _ = try await repository.updateHousehold(missing)
            XCTFail("Expected household not found error")
        } catch {
            assertError(error, equals: ErrandRepositoryError.householdNotFound)
        }
    }

    func testErrandCRUD() async throws {
        let clock = TestClock(fixedNow)
        let repository = makeRepository(clock: clock)
        let household = try await createHousehold(in: repository)

        let errand = makeErrand(householdID: household.id)
        let created = try await repository.createErrand(errand)
        XCTAssertEqual(created, errand)
        let fetched = try await repository.fetchErrand(id: errand.id)
        XCTAssertEqual(fetched, errand)
        let all = try await repository.fetchErrands()
        XCTAssertEqual(all, [errand])

        clock.advance(by: 60)
        var edited = errand
        edited.title = "Buy oat milk"
        edited.note = "Unsweetened"
        let updated = try await repository.updateErrand(edited)
        XCTAssertEqual(updated.title, "Buy oat milk")
        XCTAssertEqual(updated.note, "Unsweetened")
        XCTAssertEqual(updated.updatedAt, clock.now)
        let refetched = try await repository.fetchErrand(id: errand.id)
        XCTAssertEqual(refetched, updated)

        try await repository.deleteErrand(id: errand.id)
        let deleted = try await repository.fetchErrand(id: errand.id)
        XCTAssertNil(deleted)
        let empty = try await repository.fetchErrands()
        XCTAssertTrue(empty.isEmpty)

        do {
            try await repository.deleteErrand(id: errand.id)
            XCTFail("Expected errand not found error")
        } catch {
            assertError(error, equals: ErrandRepositoryError.errandNotFound(errand.id))
        }
    }

    func testCreateErrandRequiresHousehold() async {
        let clock = TestClock(fixedNow)
        let repository = makeRepository(clock: clock)
        do {
            _ = try await repository.createErrand(makeErrand(householdID: "house-1"))
            XCTFail("Expected household not found error")
        } catch {
            assertError(error, equals: ErrandRepositoryError.householdNotFound)
        }
    }

    func testCreateErrandRejectsInvalidInput() async throws {
        let clock = TestClock(fixedNow)
        let repository = makeRepository(clock: clock)
        let household = try await createHousehold(in: repository)

        do {
            _ = try await repository.createErrand(makeErrand(householdID: "other-house"))
            XCTFail("Expected household mismatch error")
        } catch {
            assertError(error, equals: ErrandRepositoryError.householdMismatch)
        }
        do {
            _ = try await repository.createErrand(
                makeErrand(householdID: household.id, assigneeID: "ghost")
            )
            XCTFail("Expected assignee not member error")
        } catch {
            assertError(error, equals: ErrandRepositoryError.assigneeNotMember("ghost"))
        }
        do {
            _ = try await repository.createErrand(makeErrand(householdID: household.id, title: " "))
            XCTFail("Expected empty title error")
        } catch {
            assertError(error, equals: ErrandValidationError.emptyTitle)
        }

        _ = try await repository.createErrand(makeErrand(householdID: household.id))
        do {
            _ = try await repository.createErrand(makeErrand(householdID: household.id))
            XCTFail("Expected duplicate errand error")
        } catch {
            assertError(error, equals: ErrandRepositoryError.errandAlreadyExists("errand-1"))
        }
    }

    func testUpdateErrandRejectsStatusAndHouseholdChanges() async throws {
        let clock = TestClock(fixedNow)
        let repository = makeRepository(clock: clock)
        let household = try await createHousehold(in: repository)
        let owner = try await ownerID(in: repository)
        let errand = try await repository.createErrand(makeErrand(householdID: household.id))

        var edited = errand
        edited.status = .claimed
        edited.assigneeID = owner
        do {
            _ = try await repository.updateErrand(edited)
            XCTFail("Expected status change not allowed error")
        } catch {
            assertError(error, equals: ErrandRepositoryError.statusChangeNotAllowed)
        }

        edited = errand
        edited.householdID = "other-house"
        do {
            _ = try await repository.updateErrand(edited)
            XCTFail("Expected household mismatch error")
        } catch {
            assertError(error, equals: ErrandRepositoryError.householdMismatch)
        }
    }

    func testStatusUpdateFlow() async throws {
        let clock = TestClock(fixedNow)
        let repository = makeRepository(clock: clock)
        let household = try await createHousehold(in: repository)
        let owner = try await ownerID(in: repository)
        let errand = try await repository.createErrand(makeErrand(householdID: household.id))

        clock.advance(by: 60)
        let claimed = try await repository.updateErrandStatus(id: errand.id, to: .claimed, assigneeID: owner)
        XCTAssertEqual(claimed.status, .claimed)
        XCTAssertEqual(claimed.assigneeID, owner)
        XCTAssertEqual(claimed.updatedAt, clock.now)

        clock.advance(by: 60)
        let onMyWay = try await repository.updateErrandStatus(id: errand.id, to: .onMyWay, assigneeID: owner)
        XCTAssertEqual(onMyWay.status, .onMyWay)
        XCTAssertEqual(onMyWay.assigneeID, owner)

        clock.advance(by: 60)
        let done = try await repository.updateErrandStatus(id: errand.id, to: .done)
        XCTAssertEqual(done.status, .done)
        XCTAssertEqual(done.assigneeID, owner)
        XCTAssertEqual(done.updatedAt, clock.now)

        do {
            _ = try await repository.updateErrandStatus(id: errand.id, to: .open)
            XCTFail("Expected invalid transition error")
        } catch {
            assertError(
                error,
                equals: ErrandValidationError.invalidTransition(from: .done, to: .open)
            )
        }
        let fetched = try await repository.fetchErrand(id: errand.id)
        XCTAssertEqual(fetched, done)
    }

    func testStatusUpdateAssigneeChecks() async throws {
        let clock = TestClock(fixedNow)
        let repository = makeRepository(clock: clock)
        let household = try await createHousehold(in: repository)
        let owner = try await ownerID(in: repository)
        let errand = try await repository.createErrand(makeErrand(householdID: household.id))

        do {
            _ = try await repository.updateErrandStatus(id: errand.id, to: .claimed, assigneeID: "ghost")
            XCTFail("Expected assignee not member error")
        } catch {
            assertError(error, equals: ErrandRepositoryError.assigneeNotMember("ghost"))
        }

        let fetchedHousehold = try await repository.fetchHousehold()
        var updatedHousehold = try XCTUnwrap(fetchedHousehold)
        updatedHousehold.members.append(
            Member(id: "member-2", displayName: "Sam", role: .member, updatedAt: fixedNow)
        )
        _ = try await repository.updateHousehold(updatedHousehold)

        _ = try await repository.updateErrandStatus(id: errand.id, to: .claimed, assigneeID: owner)
        do {
            _ = try await repository.updateErrandStatus(id: errand.id, to: .onMyWay, assigneeID: "member-2")
            XCTFail("Expected assignee mismatch error")
        } catch {
            assertError(
                error,
                equals: ErrandValidationError.assigneeMismatch(expected: owner, actual: "member-2")
            )
        }
        do {
            _ = try await repository.updateErrandStatus(id: errand.id, to: .onMyWay, assigneeID: "ghost")
            XCTFail("Expected assignee mismatch error")
        } catch {
            assertError(
                error,
                equals: ErrandValidationError.assigneeMismatch(expected: owner, actual: "ghost")
            )
        }
    }

    func testMissingErrandErrors() async throws {
        let clock = TestClock(fixedNow)
        let repository = makeRepository(clock: clock)
        let household = try await createHousehold(in: repository)
        do {
            _ = try await repository.updateErrandStatus(id: "missing", to: .claimed, assigneeID: "member-1")
            XCTFail("Expected errand not found error")
        } catch {
            assertError(error, equals: ErrandRepositoryError.errandNotFound("missing"))
        }
        do {
            _ = try await repository.updateErrand(makeErrand(householdID: household.id, id: "missing"))
            XCTFail("Expected errand not found error")
        } catch {
            assertError(error, equals: ErrandRepositoryError.errandNotFound("missing"))
        }
        do {
            try await repository.deleteErrand(id: "missing")
            XCTFail("Expected errand not found error")
        } catch {
            assertError(error, equals: ErrandRepositoryError.errandNotFound("missing"))
        }
    }

    func testFetchActivityStateUsesActiveErrandOrder() async throws {
        let clock = TestClock(fixedNow)
        let repository = makeRepository(clock: clock)
        let household = try await createHousehold(in: repository)
        let owner = try await ownerID(in: repository)
        let open = try await repository.createErrand(
            makeErrand(householdID: household.id, id: "open", title: "Open")
        )
        let claimed = try await repository.createErrand(
            makeErrand(householdID: household.id, id: "claimed", title: "Claimed")
        )
        _ = try await repository.updateErrandStatus(id: claimed.id, to: .claimed, assigneeID: owner)
        let snoozed = try await repository.createErrand(
            makeErrand(householdID: household.id, id: "snoozed", title: "Snoozed")
        )
        _ = try await repository.updateErrandStatus(id: snoozed.id, to: .snoozed)

        let state = try await repository.fetchActivityState(now: clock.now)
        XCTAssertEqual(state.currentErrand?.id, "claimed")
        XCTAssertEqual(state.nextErrands.map(\.id), [open.id])
        XCTAssertEqual(state.updatedAt, clock.now)
    }
}
