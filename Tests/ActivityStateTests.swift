import XCTest
@testable import ErrandPulse

final class ActivityStateTests: XCTestCase {
    private let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

    private func date(_ offset: TimeInterval) -> Date {
        baseDate.addingTimeInterval(offset)
    }

    private func makeErrand(
        id: String,
        status: ErrandStatus = .open,
        assigneeID: String? = nil,
        dueStart: Date? = nil,
        dueEnd: Date? = nil,
        createdAt: Date? = nil
    ) -> Errand {
        let created = createdAt ?? date(0)
        return Errand(
            id: id,
            householdID: "house-1",
            title: "Errand \(id)",
            status: status,
            assigneeID: assigneeID,
            dueStart: dueStart,
            dueEnd: dueEnd,
            createdAt: created,
            updatedAt: created
        )
    }

    func testEmptyErrands() {
        let now = date(1000)
        let state = ActivityState(errands: [], now: now)
        XCTAssertNil(state.currentErrand)
        XCTAssertTrue(state.nextErrands.isEmpty)
        XCTAssertTrue(state.isEmpty)
        XCTAssertEqual(state.updatedAt, now)
    }

    func testSingleErrand() {
        let now = date(1000)
        let errand = makeErrand(id: "only")
        let state = ActivityState(errands: [errand], now: now)
        XCTAssertEqual(state.currentErrand, errand)
        XCTAssertTrue(state.nextErrands.isEmpty)
        XCTAssertFalse(state.isEmpty)
    }

    func testStatusPriorityAndNextTwo() {
        let now = date(1000)
        let onMyWay = makeErrand(id: "on-my-way", status: .onMyWay, assigneeID: "m1", dueStart: date(500))
        let claimedLater = makeErrand(id: "claimed-later", status: .claimed, assigneeID: "m1", dueStart: date(700))
        let claimedEarlier = makeErrand(id: "claimed-earlier", status: .claimed, assigneeID: "m1", dueStart: date(600))
        let openSoon = makeErrand(id: "open-soon", status: .open, dueStart: date(300))
        let openNoDue = makeErrand(id: "open-no-due", status: .open, createdAt: date(-100))
        let done = makeErrand(id: "done", status: .done, assigneeID: "m1")
        let snoozed = makeErrand(id: "snoozed", status: .snoozed)
        let errands = [openNoDue, done, openSoon, claimedLater, snoozed, onMyWay, claimedEarlier]
        let state = ActivityState(errands: errands, now: now)
        XCTAssertEqual(state.currentErrand?.id, "on-my-way")
        XCTAssertEqual(state.nextErrands.map(\.id), ["claimed-earlier", "claimed-later"])
        XCTAssertEqual(state.nextErrands.count, 2)
        XCTAssertFalse(state.nextErrands.contains(where: { $0.id == "done" || $0.id == "snoozed" }))
        XCTAssertEqual(state.updatedAt, now)
    }

    func testOpenErrandsSortByDueDateThenCreationDate() {
        let now = date(1000)
        let undated = makeErrand(id: "undated", createdAt: date(-400))
        let dueLater = makeErrand(id: "due-later", dueStart: date(200), createdAt: date(10))
        let dueSooner = makeErrand(id: "due-sooner", dueStart: date(100), createdAt: date(20))
        let secondUndated = makeErrand(id: "second-undated", createdAt: date(-500))
        let state = ActivityState(
            errands: [undated, dueLater, dueSooner, secondUndated],
            now: now
        )
        XCTAssertEqual(state.currentErrand?.id, "due-sooner")
        XCTAssertEqual(state.nextErrands.map(\.id), ["due-later", "second-undated"])
    }

    func testTieBreakerUsesIdentifier() {
        let sameDate = date(50)
        let first = makeErrand(id: "a", dueStart: sameDate, createdAt: sameDate)
        let second = makeErrand(id: "b", dueStart: sameDate, createdAt: sameDate)
        let state = ActivityState(errands: [second, first], now: date(100))
        XCTAssertEqual(state.currentErrand?.id, "a")
        XCTAssertEqual(state.nextErrands.map(\.id), ["b"])
    }

    func testCodableRoundTrip() throws {
        let state = ActivityState(
            currentErrand: makeErrand(id: "current", status: .claimed, assigneeID: "m1", dueStart: date(100)),
            nextErrands: [makeErrand(id: "next")],
            updatedAt: date(200)
        )
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(ActivityState.self, from: data)
        XCTAssertEqual(decoded, state)
    }
}
