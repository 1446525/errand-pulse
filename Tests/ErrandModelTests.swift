import XCTest
@testable import ErrandPulse

final class ErrandStatusTests: XCTestCase {
    func testRawValuesMatchStoredCloudKitValues() {
        XCTAssertEqual(
            ErrandStatus.allCases.map(\.rawValue),
            ["open", "claimed", "onMyWay", "done", "snoozed"]
        )
    }

    func testAllowedTransitions() {
        XCTAssertEqual(ErrandStatus.open.allowedTransitions, [.claimed, .snoozed])
        XCTAssertEqual(ErrandStatus.claimed.allowedTransitions, [.onMyWay, .open, .snoozed])
        XCTAssertEqual(ErrandStatus.onMyWay.allowedTransitions, [.done, .snoozed])
        XCTAssertEqual(ErrandStatus.snoozed.allowedTransitions, [.open, .claimed])
        XCTAssertTrue(ErrandStatus.done.allowedTransitions.isEmpty)
    }

    func testCanTransitionRejectsInvalidAndSameStatus() {
        XCTAssertTrue(ErrandStatus.open.canTransition(to: .claimed))
        XCTAssertFalse(ErrandStatus.open.canTransition(to: .onMyWay))
        XCTAssertFalse(ErrandStatus.open.canTransition(to: .open))
        XCTAssertFalse(ErrandStatus.claimed.canTransition(to: .done))
        XCTAssertFalse(ErrandStatus.onMyWay.canTransition(to: .claimed))
        XCTAssertFalse(ErrandStatus.done.canTransition(to: .open))
        XCTAssertFalse(ErrandStatus.snoozed.canTransition(to: .snoozed))
    }

    func testDisplayNamesAndActiveFlags() {
        XCTAssertEqual(ErrandStatus.open.displayName, "Open")
        XCTAssertEqual(ErrandStatus.onMyWay.displayName, "On my way")
        XCTAssertTrue(ErrandStatus.open.isActive)
        XCTAssertTrue(ErrandStatus.claimed.isActive)
        XCTAssertTrue(ErrandStatus.onMyWay.isActive)
        XCTAssertFalse(ErrandStatus.done.isActive)
        XCTAssertFalse(ErrandStatus.snoozed.isActive)
    }
}

final class ErrandTests: XCTestCase {
    private let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

    private func makeErrand(
        id: String = "errand-1",
        householdID: String = "house-1",
        title: String = "Buy milk",
        status: ErrandStatus = .open,
        assigneeID: String? = nil,
        dueStart: Date? = nil,
        dueEnd: Date? = nil
    ) -> Errand {
        Errand(
            id: id,
            householdID: householdID,
            title: title,
            note: "",
            status: status,
            assigneeID: assigneeID,
            dueStart: dueStart,
            dueEnd: dueEnd,
            createdAt: baseDate,
            updatedAt: baseDate
        )
    }

    func testValidateAcceptsValidErrand() {
        let errand = makeErrand(
            status: .claimed,
            assigneeID: "member-1",
            dueStart: baseDate,
            dueEnd: baseDate.addingTimeInterval(60)
        )
        XCTAssertNoThrow(try errand.validate())
    }

    func testValidateRejectsInvalidFields() {
        XCTAssertThrowsError(try makeErrand(title: "   ").validate()) { error in
            assertError(error, equals: ErrandValidationError.emptyTitle)
        }
        XCTAssertThrowsError(try makeErrand(householdID: "").validate()) { error in
            assertError(error, equals: ErrandValidationError.missingHouseholdID)
        }
        XCTAssertThrowsError(try makeErrand(assigneeID: " ").validate()) { error in
            assertError(error, equals: ErrandValidationError.invalidAssignee)
        }
        XCTAssertThrowsError(try makeErrand(status: .claimed).validate()) { error in
            assertError(error, equals: ErrandValidationError.assigneeRequired)
        }
        let dueStart = baseDate.addingTimeInterval(120)
        let dueEnd = baseDate.addingTimeInterval(60)
        XCTAssertThrowsError(try makeErrand(dueStart: dueStart, dueEnd: dueEnd).validate()) { error in
            assertError(error, equals: ErrandValidationError.invalidDueDateRange)
        }
    }

    func testClaimStartAndCompleteFlow() throws {
        var errand = makeErrand()
        errand = try errand.transitioning(
            to: .claimed,
            assigneeID: "member-1",
            now: baseDate.addingTimeInterval(10)
        )
        XCTAssertEqual(errand.status, .claimed)
        XCTAssertEqual(errand.assigneeID, "member-1")
        XCTAssertEqual(errand.updatedAt, baseDate.addingTimeInterval(10))

        errand = try errand.transitioning(
            to: .onMyWay,
            assigneeID: "member-1",
            now: baseDate.addingTimeInterval(20)
        )
        XCTAssertEqual(errand.status, .onMyWay)
        XCTAssertEqual(errand.assigneeID, "member-1")

        errand = try errand.transitioning(
            to: .done,
            assigneeID: "member-1",
            now: baseDate.addingTimeInterval(30)
        )
        XCTAssertEqual(errand.status, .done)
        XCTAssertEqual(errand.assigneeID, "member-1")
        XCTAssertEqual(errand.updatedAt, baseDate.addingTimeInterval(30))
    }

    func testClaimRequiresAssignee() {
        let errand = makeErrand()
        XCTAssertThrowsError(try errand.transitioning(to: .claimed)) { error in
            assertError(error, equals: ErrandValidationError.assigneeRequired)
        }
        XCTAssertThrowsError(try errand.transitioning(to: .claimed, assigneeID: "  ")) { error in
            assertError(error, equals: ErrandValidationError.assigneeRequired)
        }
    }

    func testInvalidTransitionThrows() {
        let errand = makeErrand()
        XCTAssertThrowsError(try errand.transitioning(to: .onMyWay, assigneeID: "member-1")) { error in
            assertError(
                error,
                equals: ErrandValidationError.invalidTransition(from: .open, to: .onMyWay)
            )
        }
        let done = makeErrand(status: .done, assigneeID: "member-1")
        XCTAssertThrowsError(try done.transitioning(to: .open)) { error in
            assertError(
                error,
                equals: ErrandValidationError.invalidTransition(from: .done, to: .open)
            )
        }
    }

    func testAssigneeMismatchIsRejected() {
        let claimed = makeErrand(status: .claimed, assigneeID: "member-1")
        XCTAssertThrowsError(try claimed.transitioning(to: .onMyWay, assigneeID: "member-2")) { error in
            assertError(
                error,
                equals: ErrandValidationError.assigneeMismatch(
                    expected: "member-1",
                    actual: "member-2"
                )
            )
        }
        let onMyWay = makeErrand(status: .onMyWay, assigneeID: "member-1")
        XCTAssertThrowsError(try onMyWay.transitioning(to: .done, assigneeID: "member-2")) { error in
            assertError(
                error,
                equals: ErrandValidationError.assigneeMismatch(
                    expected: "member-1",
                    actual: "member-2"
                )
            )
        }
        XCTAssertNoThrow(try onMyWay.transitioning(to: .done))
    }

    func testReleaseClearsAssignee() throws {
        let claimed = makeErrand(status: .claimed, assigneeID: "member-1")
        let released = try claimed.transitioning(to: .open, now: baseDate.addingTimeInterval(5))
        XCTAssertEqual(released.status, .open)
        XCTAssertNil(released.assigneeID)
    }

    func testSnoozeAndResumeRules() throws {
        let open = makeErrand()
        let snoozed = try open.transitioning(to: .snoozed, now: baseDate.addingTimeInterval(5))
        XCTAssertEqual(snoozed.status, .snoozed)
        let resumed = try snoozed.transitioning(to: .open, now: baseDate.addingTimeInterval(10))
        XCTAssertEqual(resumed.status, .open)
        XCTAssertNil(resumed.assigneeID)

        let claimed = makeErrand(status: .claimed, assigneeID: "member-1")
        XCTAssertThrowsError(try claimed.transitioning(to: .snoozed, assigneeID: "member-2")) { error in
            assertError(
                error,
                equals: ErrandValidationError.assigneeMismatch(
                    expected: "member-1",
                    actual: "member-2"
                )
            )
        }
        let snoozedClaimed = try claimed.transitioning(to: .snoozed)
        XCTAssertEqual(snoozedClaimed.assigneeID, "member-1")
        let reclaimed = try snoozedClaimed.transitioning(to: .claimed, assigneeID: "member-2")
        XCTAssertEqual(reclaimed.assigneeID, "member-2")
    }

    func testCodableRoundTrip() throws {
        let errand = Errand(
            id: "errand-42",
            householdID: "house-1",
            title: "Pick up parcel",
            note: "At the front desk",
            status: .onMyWay,
            assigneeID: "member-1",
            dueStart: baseDate,
            dueEnd: baseDate.addingTimeInterval(3600),
            createdAt: baseDate,
            updatedAt: baseDate.addingTimeInterval(120)
        )
        let data = try JSONEncoder().encode(errand)
        let decoded = try JSONDecoder().decode(Errand.self, from: data)
        XCTAssertEqual(decoded, errand)
    }
}
