import XCTest
@testable import ErrandPulse

final class LocalHouseholdCacheTests: XCTestCase {
    private var tempDirectory: URL?
    private let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

    override func setUpWithError() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "ErrandPulseCacheTests-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        tempDirectory = directory
    }

    override func tearDownWithError() throws {
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
        tempDirectory = nil
    }

    private func makeStore() throws -> (store: LocalHouseholdCache, directory: URL) {
        let directory = try XCTUnwrap(tempDirectory)
        return (LocalHouseholdCache(directoryURL: directory), directory)
    }

    private func makeSnapshot(title: String = "Buy milk") -> HouseholdSnapshot {
        let owner = Member(id: "m1", displayName: "Alex", role: .owner, updatedAt: baseDate)
        let household = Household(
            id: "house-1",
            name: "Home",
            ownerDisplayName: "Alex",
            members: [owner],
            createdAt: baseDate,
            updatedAt: baseDate
        )
        let errand = Errand(
            id: "errand-1",
            householdID: household.id,
            title: title,
            note: "Note",
            status: .claimed,
            assigneeID: owner.id,
            dueStart: baseDate,
            dueEnd: baseDate.addingTimeInterval(3600),
            createdAt: baseDate,
            updatedAt: baseDate.addingTimeInterval(50)
        )
        return HouseholdSnapshot(household: household, errands: [errand])
    }

    func testLoadReturnsNilWhenCacheIsMissing() throws {
        let context = try makeStore()
        XCTAssertNil(try context.store.loadSnapshot())
    }

    func testSaveAndLoadRoundTrip() throws {
        let context = try makeStore()
        let snapshot = makeSnapshot()
        try context.store.saveSnapshot(snapshot)
        let cacheURL = context.directory.appendingPathComponent(LocalHouseholdCache.cacheFileName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheURL.path))

        let reloadedStore = LocalHouseholdCache(directoryURL: context.directory)
        let loaded = try reloadedStore.loadSnapshot()
        XCTAssertEqual(loaded, snapshot)
    }

    func testSaveOverwritesExistingSnapshot() throws {
        let context = try makeStore()
        try context.store.saveSnapshot(makeSnapshot(title: "First"))
        let second = makeSnapshot(title: "Second")
        try context.store.saveSnapshot(second)
        let loaded = try context.store.loadSnapshot()
        XCTAssertEqual(loaded, second)
    }

    func testClearRemovesSnapshot() throws {
        let context = try makeStore()
        try context.store.saveSnapshot(makeSnapshot())
        try context.store.clear()
        XCTAssertNil(try context.store.loadSnapshot())
        XCTAssertNoThrow(try context.store.clear())
    }
}
